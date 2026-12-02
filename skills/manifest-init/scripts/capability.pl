#!/usr/bin/perl
# capability.pl — Orchestrator-side capability issuer for the Manifest Task
# Write Gate.
#
# The Main Orchestrator is the only Todoing API client and lock-token custodian.
# Authorization lifecycle (approved order):
#   1. After the user approves a task and the Orchestrator has acquired and
#      confirmed the Todoing lock (--lock-acquired-at), it issues a short-lived
#      capability bound to exactly one project, one ZCode session, and one task.
#      Any previous capability for the session is revoked first, so a stale
#      fencing generation never remains valid after a re-acquisition.
#   2. The Orchestrator renews the capability only after a successful Todoing
#      lock heartbeat (--heartbeat-ok-at). The capability lifetime never exceeds
#      the remaining lock lifetime.
#   3. The Orchestrator revokes the capability on lock loss, heartbeat error,
#      task terminal state, cancellation, or session end (revoke --reason).
# The PreToolUse handler (task_write_gate.pl) verifies both the capability and
# the lock-state sidecar on every mutation.
#
# This tool never receives, stores, or prints the Todoing lock token. It records
# only non-secret lock metadata (owner id, fencing generation, lock expiry, the
# timestamp of the lock confirmation) supplied by the Orchestrator. The model is
# cooperative: the MAC provides tamper-evidence within the workflow, not
# isolation from processes sharing the same OS rights.
#
# Usage:
#   capability.pl ensure-key --project <dir>
#   capability.pl issue    --project <dir> --session <id> --task <id> --generation <n>
#                          --lock-acquired-at <epoch> --lock-expires-at <epoch>
#                          [--owner <id>] [--ttl <seconds>] [--now <epoch>]
#   capability.pl renew    --project <dir> --session <id> --generation <n>
#                          --heartbeat-ok-at <epoch> --lock-expires-at <epoch>
#                          [--task <id>] [--owner <id>] [--ttl <seconds>] [--now <epoch>]
#   capability.pl renew    --project <dir> --session <id> --generation <n>
#                          --heartbeat-ok-at <epoch> --lock-expires-at <epoch>
#                          [--task <id>] [--owner <id>] [--ttl <seconds>] [--now <epoch>]
#   capability.pl revoke   --project <dir> --session <id> [--reason <reason>]
#                          reason: lock-loss | heartbeat-error | task-terminal |
#                                  task-cancelled | session-end | unspecified
#   capability.pl status   --project <dir> [--session <id>]
#
# Output: a single JSON object on stdout. Exit 0 on success, non-zero on abort.
#
# Core modules only (JSON::PP, Getopt::Long, File::Spec).

use strict;
use warnings;
use JSON::PP ();
use Getopt::Long ();
use File::Spec ();

# An absolute path is required: a relative require() would be resolved against
# @INC rather than the CWD.
my $LIB = File::Spec->rel2abs(__FILE__);
$LIB =~ s{\\}{/}g;
$LIB =~ s{[^/]+$}{};
$LIB .= 'hook-dispatch/task_write_gate_lib.pl';
require $LIB;

sub emit {
    my ($data) = @_;
    print JSON::PP->new->canonical(1)->utf8(0)->encode($data), "\n";
}

sub abort {
    my ($code, $msg) = @_;
    emit({ status => 'aborted', error => $code, message => $msg });
    exit 1;
}

my %opt;
Getopt::Long::Configure('no_auto_abbrev', 'no_ignore_case');
Getopt::Long::GetOptionsFromArray(
    \@ARGV, \%opt,
    'project=s', 'session=s', 'task=s', 'owner=s', 'generation=s',
    'ttl=s', 'now=s', 'key-hex=s', 'lock-acquired-at=s', 'heartbeat-ok-at=s',
    'lock-expires-at=s', 'reason=s',
) or abort('USAGE', 'invalid options');

my $command = shift @ARGV;
abort('USAGE', 'missing command') unless defined $command && length $command;
abort('USAGE', "unknown argument(s): @ARGV") if @ARGV;

my $project = $opt{project};
abort('USAGE', '--project is required') unless defined $project && length $project;
abort('IO_ERROR', "project directory not found: $project") unless -d $project;

my $project_canon = Manifest::TaskWriteGate::canonical_path($project);

# ----------------------------------------------------------------------------
# Argument validation helpers
# ----------------------------------------------------------------------------
sub require_epoch {
    my ($name, $v) = @_;
    abort('USAGE', "$name is required") unless defined $v && length $v;
    abort('USAGE', "$name must be an integer epoch") unless $v =~ /^\d+$/;
    return $v + 0;
}

sub require_session {
    my ($what) = @_;
    my $session = $opt{session};
    abort('USAGE', "--session is required") unless defined $session && length $session;
    abort('USAGE', "--session must not contain path separators or traversal")
        if $session =~ m{[/\\]} || $session =~ /\.\./;
    return $session;
}

sub require_generation {
    my ($what) = @_;
    my $g = $opt{generation};
    abort('USAGE', "--generation is required") unless defined $g && length $g;
    abort('USAGE', "--generation must be a non-negative integer")
        unless $g =~ /^\d+$/;
    return $g + 0;
}

sub load_or_create_key {
    # Test hook: --key-hex overrides the key (only used for issue). The key is
    # written with restrictive permissions either way.
    my $key = Manifest::TaskWriteGate::load_key($project);
    return $key if defined $key;
    if (defined $opt{'key-hex'} && $opt{'key-hex'} =~ /^[0-9a-fA-F]{64}$/) {
        $key = lc $opt{'key-hex'};
    } else {
        $key = Manifest::TaskWriteGate::random_key_hex();
    }
    Manifest::TaskWriteGate::write_key($project, $key)
        or abort('IO_ERROR', 'cannot write capability key');
    return $key;
}

# ----------------------------------------------------------------------------
# Commands
# ----------------------------------------------------------------------------
if ($command eq 'ensure-key') {
    if (defined(Manifest::TaskWriteGate::load_key($project))) {
        emit({ status => 'ok', key => 'present' });
        exit 0;
    }
    my $key = Manifest::TaskWriteGate::random_key_hex();
    Manifest::TaskWriteGate::write_key($project, $key)
        or abort('IO_ERROR', 'cannot write capability key');
    emit({ status => 'ok', key => 'created' });
    exit 0;
}

if ($command eq 'issue' || $command eq 'renew') {
    my $session = require_session('issue');
    my $task    = $opt{task};
    my $owner_override = defined $opt{owner} && length $opt{owner} ? $opt{owner} : undef;
    my $generation = require_generation('issue/renew');
    my $now = defined $opt{now} ? $opt{now} : time();
    abort('USAGE', '--now must be an integer epoch') unless $now =~ /^\d+$/;

    # --ttl must be a positive integer and must not exceed the remaining lock
    # lifetime; the caller passes the lock expiry and the confirmation time.
    my $ttl = defined $opt{ttl} ? $opt{ttl} : 3600;
    abort('USAGE', '--ttl must be a positive integer (seconds)')
        unless $ttl =~ /^\d+$/ && $ttl >= 1;

    my $lock_expires_at = require_epoch('--lock-expires-at', $opt{'lock-expires-at'});

    if ($command eq 'issue') {
        abort('USAGE', '--task is required') unless defined $task && length $task;
        my $owner = defined $owner_override ? $owner_override : 'manifest-orchestrator';
        my $acquired_at = require_epoch('--lock-acquired-at', $opt{'lock-acquired-at'});
        abort('USAGE', '--lock-acquired-at must not be in the future') if $acquired_at > $now;
        my $remaining = $lock_expires_at - $now;
        abort('LOCK_EXPIRED', 'todoing lock is already expired; cannot issue a capability')
            if $remaining <= 0;
        abort('LOCK_TTL_EXCEEDED',
            "requested ttl ${ttl}s exceeds remaining lock lifetime ${remaining}s")
            if $ttl > $remaining;

        # Fence the previous authorization: any surviving capability for this
        # session is revoked before the new one is written, so an old fencing
        # generation never remains valid after a re-acquisition.
        my $previous_revoked = Manifest::TaskWriteGate::load_capability($project, $session);
        Manifest::TaskWriteGate::revoke_capability($project, $session);
        Manifest::TaskWriteGate::revoke_lock_state($project, $session);

        my $key = load_or_create_key();

        my %claims = (
            v                   => 2,
            project             => $project_canon,
            session             => $session,
            task                => $task,
            lock_owner          => $owner,
            fencing_generation  => $generation,
            issued_at           => $now,
            expires_at          => $now + $ttl,
            lock_expires_at     => $lock_expires_at,
            lock_confirmed_at   => $acquired_at,
            lock_confirmation   => 'acquired',
        );
        $claims{mac} = Manifest::TaskWriteGate::compute_mac(\%claims, $key);
        Manifest::TaskWriteGate::write_capability($project, \%claims)
            or abort('IO_ERROR', 'cannot write capability');

        my %state = (
            v                   => 1,
            project             => $project_canon,
            session             => $session,
            task                => $task,
            lock_owner          => $owner,
            fencing_generation  => $generation,
            lock_expires_at     => $lock_expires_at,
            lock_confirmed_at   => $acquired_at,
            lock_confirmation   => 'acquired',
            updated_at          => $now,
        );
        $state{mac} = Manifest::TaskWriteGate::compute_mac(\%state, $key);
        Manifest::TaskWriteGate::write_lock_state($project, \%state)
            or abort('IO_ERROR', 'cannot write lock state');

        emit({
            status        => 'ok',
            command       => 'issue',
            project       => $project_canon,
            session       => $session,
            task          => $task,
            lock_owner    => $owner,
            fencing_generation => $generation,
            lock_expires_at   => $lock_expires_at,
            lock_confirmed_at => $acquired_at,
            lock_confirmation => 'acquired',
            expires_at    => $now + $ttl,
            previous_capability_revoked => defined $previous_revoked ? JSON::PP::true : JSON::PP::false,
        });
        exit 0;
    }

    # renew requires an existing, verifiable capability and lock state.
    my $existing = Manifest::TaskWriteGate::load_capability($project, $session);
    abort('NO_CAPABILITY', 'no capability for session $session; use issue') unless defined $existing;
    my $existing_state = Manifest::TaskWriteGate::load_lock_state($project, $session);

    my $key = Manifest::TaskWriteGate::load_key($project);
    abort('NO_KEY', 'no capability key; cannot verify the existing state') unless defined $key;

    my ($c_ok, $c_why) = Manifest::TaskWriteGate::validate_capability(
        $project_canon, $session, $existing, $key, $now);
    abort('INVALID_CAPABILITY', "existing capability is invalid: $c_why") unless $c_ok;

    my ($s_ok, $s_why) = Manifest::TaskWriteGate::validate_lock_state(
        $project_canon, $session, $existing_state, $key, $now);
    abort('INVALID_LOCK_STATE', "existing lock state is invalid: $s_why") unless $s_ok;

    # The sidecar is the lock-state confirmation; it must describe the same
    # authorization (fencing generation, task, owner) or the lock state cannot
    # be confirmed and renewal must fail closed.
    abort('INVALID_LOCK_STATE', 'lock-state fencing generation mismatch; use issue')
        if $existing_state->{fencing_generation} != $generation
            || $existing_state->{fencing_generation} != $existing->{fencing_generation};
    abort('INVALID_LOCK_STATE', 'lock-state task mismatch; use issue')
        if $existing_state->{task} ne $existing->{task};
    abort('INVALID_LOCK_STATE', 'lock-state owner mismatch; use issue')
        if $existing_state->{lock_owner} ne $existing->{lock_owner};

    # The passed generation is the identity of the lock; it must match. A
    # different generation is a re-acquisition, not a renewal.
    abort('GENERATION_MISMATCH', 'fencing generation changed; use issue')
        if $existing->{fencing_generation} != $generation;

    abort('LOCK_CHANGED', 'lock expiry changed; use issue')
        if $lock_expires_at != $existing_state->{lock_expires_at};

    my $heartbeat_ok_at = require_epoch('--heartbeat-ok-at', $opt{'heartbeat-ok-at'});
    abort('USAGE', '--heartbeat-ok-at must not be in the future') if $heartbeat_ok_at > $now;
    abort('USAGE', '--heartbeat-ok-at must not be later than the lock expiry')
        if $heartbeat_ok_at > $lock_expires_at;

    # Refusing a stale heartbeat: the confirmation must postdate the capability
    # being renewed, otherwise the heartbeat proves nothing about the current
    # capability.
    abort('STALE_HEARTBEAT', 'heartbeat must be newer than the existing capability')
        if $heartbeat_ok_at < $existing->{issued_at};

    # Task/owner are inherited from the existing capability when not passed;
    # an explicit mismatch is a different authorization, never a renewal.
    $task = $existing->{task} unless defined $task && length $task;
    abort('TASK_MISMATCH', 'task changed; use issue') if defined $task && $task ne $existing->{task};
    my $owner = defined $owner_override ? $owner_override : $existing->{lock_owner};
    abort('OWNER_MISMATCH', 'owner changed; use issue')
        if defined $owner_override && $owner_override ne $existing->{lock_owner};

    my $remaining = $lock_expires_at - $now;
    abort('LOCK_EXPIRED', 'todoing lock is already expired; cannot renew') if $remaining <= 0;
    abort('LOCK_TTL_EXCEEDED',
        "requested ttl ${ttl}s exceeds remaining lock lifetime ${remaining}s")
        if $ttl > $remaining;

    my %claims = (
        v                   => 2,
        project             => $project_canon,
        session             => $session,
        task                => $existing->{task},
        lock_owner          => $existing->{lock_owner},
        fencing_generation  => $generation,
        issued_at           => $now,
        expires_at          => $now + $ttl,
        lock_expires_at     => $lock_expires_at,
        lock_confirmed_at   => $heartbeat_ok_at,
        lock_confirmation   => 'heartbeat',
    );
    $claims{mac} = Manifest::TaskWriteGate::compute_mac(\%claims, $key);
    Manifest::TaskWriteGate::write_capability($project, \%claims)
        or abort('IO_ERROR', 'cannot write capability');

    my %state = (
        v                   => 1,
        project             => $project_canon,
        session             => $session,
        task                => $existing->{task},
        lock_owner          => $existing->{lock_owner},
        fencing_generation  => $generation,
        lock_expires_at     => $lock_expires_at,
        lock_confirmed_at   => $heartbeat_ok_at,
        lock_confirmation   => 'heartbeat',
        updated_at          => $now,
    );
    $state{mac} = Manifest::TaskWriteGate::compute_mac(\%state, $key);
    Manifest::TaskWriteGate::write_lock_state($project, \%state)
        or abort('IO_ERROR', 'cannot write lock state');

    emit({
        status        => 'ok',
        command       => 'renew',
        project       => $project_canon,
        session       => $session,
        task          => $existing->{task},
        lock_owner    => $existing->{lock_owner},
        fencing_generation => $generation,
        lock_expires_at   => $lock_expires_at,
        lock_confirmed_at => $heartbeat_ok_at,
        lock_confirmation => 'heartbeat',
        expires_at    => $now + $ttl,
    });
    exit 0;
}

if ($command eq 'revoke') {
    my $session = require_session('revoke');
    my $reason = defined $opt{reason} && length $opt{reason} ? $opt{reason} : 'unspecified';
    my %reasons = map { $_ => 1 } ('lock-loss', 'heartbeat-error', 'task-terminal',
                                    'task-cancelled', 'session-end', 'unspecified');
    abort('USAGE', "unknown reason '$reason'; expected one of lock-loss, heartbeat-error, "
                 . 'task-terminal, task-cancelled, session-end, unspecified')
        unless $reasons{$reason};
    my $removed_cap   = Manifest::TaskWriteGate::revoke_capability($project, $session);
    my $removed_state = Manifest::TaskWriteGate::revoke_lock_state($project, $session);
    emit({ status => 'ok', command => 'revoke', session => $session, reason => $reason,
           capability_removed => $removed_cap ? JSON::PP::true : JSON::PP::false,
           lock_state_removed => $removed_state ? JSON::PP::true : JSON::PP::false,
         });
    exit 0;
}

if ($command eq 'status') {
    my $key = Manifest::TaskWriteGate::load_key($project);
    my $result = {
        status  => 'ok',
        command => 'status',
        project => $project_canon,
        key     => defined $key ? 'present' : 'absent',
    };
    my $session = $opt{session};
    if (defined $session && length $session) {
        my $cap = Manifest::TaskWriteGate::load_capability($project, $session);
        if (!defined $cap) {
            $result->{capability} = 'absent';
        } elsif (!defined $key) {
            $result->{capability} = 'no_key';
        } else {
            my ($ok, $why) = Manifest::TaskWriteGate::validate_capability($project_canon, $session, $cap, $key);
            $result->{capability} = $ok ? 'active' : "invalid:$why";
            $result->{task}       = $cap->{task}       if defined $cap->{task};
            $result->{lock_owner} = $cap->{lock_owner} if defined $cap->{lock_owner};
            $result->{fencing_generation} = $cap->{fencing_generation}
                if defined $cap->{fencing_generation};
            $result->{expires_at} = $cap->{expires_at} if defined $cap->{expires_at};
            $result->{lock_expires_at} = $cap->{lock_expires_at} if defined $cap->{lock_expires_at};
            $result->{lock_confirmation} = $cap->{lock_confirmation} if defined $cap->{lock_confirmation};
        }
        my $state = Manifest::TaskWriteGate::load_lock_state($project, $session);
        if (!defined $state) {
            $result->{lock_state} = 'absent';
        } elsif (!defined $key) {
            $result->{lock_state} = 'no_key';
        } else {
            my ($sok, $swhy) = Manifest::TaskWriteGate::validate_lock_state($project_canon, $session, $state, $key);
            $result->{lock_state} = $sok ? 'active' : "invalid:$swhy";
            $result->{lock_generation} = $state->{fencing_generation} if defined $state->{fencing_generation};
            $result->{lock_expires_at_state} = $state->{lock_expires_at} if defined $state->{lock_expires_at};
        }
    }
    emit($result);
    exit 0;
}

abort('USAGE', "unknown command: $command");
