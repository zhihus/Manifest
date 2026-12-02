#!/usr/bin/perl
# task_write_gate.pl — blocking PreToolUse handler for the Manifest Task Write
# Gate.
#
# Contract (approved):
#   * Input:  ZCode PreToolUse event JSON on stdin.
#   * Policy: permit Write/Edit only when the current session holds a valid
#             capability bound to this project and session; deny Bash
#             (terminal/code-execution) for the duration of an active
#             authorization; deny unconfirmed mutation-capable tools while a
#             capability is active; never touch read-only tools.
#   * Lock state: the capability is validated together with the non-secret
#             lock-state sidecar (same project/session, consistent metadata).
#             Missing, malformed, expired, inconsistent, or unverifiable
#             state fails closed. The gate never sees the Todoing lock token.
#   * Output: empty stdout on allow; on deny, a protocol JSON object with
#             hookSpecificOutput.permissionDecision = "deny" (exit 0).
#   * Failure: any unexpected error exits non-zero; for a blocking hook,
#             ZCode onError:"deny" then denies the operation (fail closed).
#
# This version is a practical agent-work-control mechanism, NOT an OS security
# boundary: it controls the agent's standard operations and does not defend
# against a process that deliberately bypasses OS restrictions with the same OS
# rights. See design.md.
#
# Core modules only. No shell. Stdout is the sole protocol channel; diagnostics
# go to stderr.

use strict;
use warnings;
use JSON::PP ();
use File::Spec ();

# Load the shared library from this handler's own directory. An absolute path is
# required: a relative require() would be resolved against @INC, not the CWD.
my $LIB = File::Spec->rel2abs(__FILE__);
$LIB =~ s{\\}{/}g;
$LIB =~ s{[^/]+$}{};
$LIB .= 'task_write_gate_lib.pl';
require $LIB;

# ---------------------------------------------------------------------------
# Protocol output helpers
# ---------------------------------------------------------------------------
sub deny {
    my ($reason) = @_;
    my $out = {
        hookSpecificOutput => {
            hookEventName            => 'PreToolUse',
            permissionDecision       => 'deny',
            permissionDecisionReason => $reason,
        },
    };
    # An explicit deny is a successful protocol response (exit 0); the decision
    # is carried in stdout. A non-zero exit would be treated as hook failure and
    # would hide this policy reason behind the generic onError fallback.
    print JSON::PP->new->canonical(1)->utf8(0)->encode($out), "\n";
    exit 0;
}

sub allow {
    exit 0;    # empty stdout: no effect
}

# ---------------------------------------------------------------------------
# Read and parse the event (fail closed on malformed input).
# ---------------------------------------------------------------------------
my $event;
{
    local $/;
    my $raw = <STDIN>;
    $raw = '' unless defined $raw;
    my $dec = eval { JSON::PP->new->utf8(0)->decode($raw) };
    unless (defined $dec && ref($dec) eq 'HASH') {
        # Malformed input: fail closed (non-zero). The dispatcher also guards
        # against this; the handler must never crash on bad input.
        print STDERR "task_write_gate: malformed event input\n";
        exit 1;
    }
    $event = $dec;
}

my $project = Manifest::TaskWriteGate::resolve_project_root($event);
my $session = Manifest::TaskWriteGate::extract_session_id($event);
my $tool    = Manifest::TaskWriteGate::extract_tool_name($event);

unless (length $tool) {
    # A PreToolUse event without a tool name cannot be classified: fail closed.
    deny('task write gate: tool name is missing from the event');
}

my $class = Manifest::TaskWriteGate::classify_tool($tool);

# Read-only tools are explicitly out of scope for this gate.
allow() if $class eq 'readonly';

# ---------------------------------------------------------------------------
# Resolve the active authorization for this project + session.
# The capability and the lock-state sidecar (non-secret lock metadata) are
# checked together: the sidecar is what lets the gate confirm the lock is
# currently held without ever seeing the Todoing token. Any state that is
# present but cannot be confirmed is treated as unconfirmable (fail closed).
# ---------------------------------------------------------------------------
# Verify the project root itself before any comparison: every existing
# component from the filesystem root down to the project root must be safe.
# An unsafe or unverifiable root is an unconfirmable state (fail closed).
my $root_unverifiable = 0;
my $root_reason = '';
if (length $project) {
    my ($rok, $rwhy) = Manifest::TaskWriteGate::verify_project_root($project);
    unless ($rok) {
        $root_unverifiable = 1;
        $root_reason = $rwhy;
    }
}

my ($active, $why) = (0, 'no_capability');
my $unconfirmable = 0;
if (!length $project) {
    $why = 'project_unresolved';
    $unconfirmable = 1;
} elsif ($root_unverifiable) {
    $why = "project_unsafe:$root_reason";
    $unconfirmable = 1;
} elsif (!length $session) {
    $why = 'session_missing';
    $unconfirmable = 1;
} else {
    my $cap   = Manifest::TaskWriteGate::load_capability($project, $session);
    my $state = Manifest::TaskWriteGate::load_lock_state($project, $session);
    if (!defined $cap && !defined $state) {
        # No evidence of any authorization for this session.
        $why = 'no_capability';
    } else {
        my $key = Manifest::TaskWriteGate::load_key($project);
        unless (defined $key) {
            # State is present but cannot be verified: fail closed.
            $why = 'no_key';
            $unconfirmable = 1;
        } else {
            if (!defined $cap) {
                # A sidecar without a capability is an inconsistent state.
                $why = 'no_capability';
                $unconfirmable = 1;
            } else {
                my ($cok, $cwhy) =
                    Manifest::TaskWriteGate::validate_capability($project, $session, $cap, $key);
                if (!$cok) {
                    $why = $cwhy;
                    $unconfirmable = 1;
                } elsif (!defined $state) {
                    $why = 'lock_state_missing';
                    $unconfirmable = 1;
                } else {
                    my ($sok, $swhy) =
                        Manifest::TaskWriteGate::validate_lock_state($project, $session, $state, $key);
                    if (!$sok) {
                        $why = "lock_state:$swhy";
                        $unconfirmable = 1;
                    } else {
                        # Consistency: the sidecar must describe the same
                        # authorization (fencing generation, task, owner,
                        # expiry, confirmation). A mismatch means the lock
                        # state cannot be confirmed.
                        my @diff;
                        push @diff, 'fencing_generation'
                            if $state->{fencing_generation} != $cap->{fencing_generation};
                        push @diff, 'task'        if $state->{task}        ne $cap->{task};
                        push @diff, 'lock_owner'   if $state->{lock_owner} ne $cap->{lock_owner};
                        push @diff, 'lock_expires_at'     if $state->{lock_expires_at}     != $cap->{lock_expires_at};
                        push @diff, 'lock_confirmed_at'   if $state->{lock_confirmed_at}   != $cap->{lock_confirmed_at};
                        push @diff, 'lock_confirmation'   if $state->{lock_confirmation}   ne $cap->{lock_confirmation};
                        if (@diff) {
                            $why = 'lock_state_inconsistent:' . join(',', @diff);
                            $unconfirmable = 1;
                        } else {
                            $active = 1;
                            $why = 'ok';
                        }
                    }
                }
            }
        }
    }
}

# ---------------------------------------------------------------------------
# Decision
# ---------------------------------------------------------------------------
if ($class eq 'write') {
    unless ($active) {
        deny("task write gate: Write/Edit requires a valid task authorization (reason: $why)");
    }
    # Target verification. The target must resolve inside the authorized project,
    # must not traverse symlinks (each component is checked, leaf included when it
    # exists), and must not be protected control state. Any unverifiable target
    # fails closed.
    my @targets = Manifest::TaskWriteGate::extract_target_paths($event);
    unless (@targets) {
        deny('task write gate: cannot verify the write target from the event payload');
    }
    for my $t (@targets) {
        my $abs = Manifest::TaskWriteGate::resolve_target_path($project, $t);
        unless (length $abs) {
            deny("task write gate: cannot resolve the write target: $t");
        }
        unless (Manifest::TaskWriteGate::target_within_project($project, $abs)) {
            deny("task write gate: target is outside the project: $t");
        }
        my ($sok, $swhy) = Manifest::TaskWriteGate::target_components_safe($project, $abs);
        unless ($sok) {
            deny("task write gate: target path is unsafe ($swhy): $t");
        }
        if (Manifest::TaskWriteGate::is_protected_target($project, $t)) {
            deny("task write gate: target is protected control state: $t");
        }
    }
    allow();
}

if ($class eq 'exec') {
    if ($active || $unconfirmable) {
        deny('task write gate: Bash is denied while a task authorization is active (or cannot be confirmed)');
    }
    # Outside an active authorization, routine shell use is unaffected.
    allow();
}

# dispatch (Agent/Task), mcp, or unknown -> unconfirmed mutation-capable tool.
# While an authorization is active (or cannot be confirmed) these must not be
# used to bypass the gate.
if ($class eq 'dispatch' || $class eq 'mcp' || $class eq 'unknown') {
    if ($active || $unconfirmable) {
        deny("task write gate: unconfirmed mutation-capable tool '$tool' is denied while a task authorization is active (or cannot be confirmed)");
    }
    allow();
}

# Defensive: any classification not handled above fails closed.
deny("task write gate: unclassified tool '$tool'");
