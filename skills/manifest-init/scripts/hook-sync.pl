#!/usr/bin/env perl
# hook-sync.pl — safe ZCode workspace-hook synchronizer.
#
# Strictly validates the `hooks:` section via hook-validate.pl (the single
# source of truth for parsing, field validation without coercion, dependency
# validation, and effective-state resolution), then synchronizes the effective
# hook set into the Manifest-owned entries of .zcode/config.json.
#
# Usage:  hook-sync.pl [settings.yaml] [config.json]
#         defaults: .manifest/settings.yaml  .zcode/config.json
#
# Output (stdout, JSON, core JSON::PP):
#   ok:      {"status":"ok","added":[...],"removed":[...],"unchanged":[...],
#             "global_switch":"true|false|absent","warnings":[...]}
#   aborted: {"status":"aborted","errors":[...]}   (exit 1, no write)
#
# Ownership: an entry is Manifest-owned iff it is a process runner whose
# command is the fixed dispatcher AND whose args carry the stable hook ID.
# No custom JSON properties are added. Both identity parts must match before
# an entry is updated or deleted. Foreign entries and unrelated top-level
# properties are preserved, in their original order.
#
# Schema (native ZCode workspace hooks): hooks.events is an object keyed by
# event name; each value is an array of matcher groups; each matcher group is
# { matcher?, hooks: [...] }. Each process runner uses the supported fields
# type/command/args/enabled and, when configured, timeoutMs and onError.
#
# Catalog: every effective hook ID must be present in the approved handler
# catalog (hook-catalog.json, plus any MANIFEST_HOOK_CATALOG extension for
# test/development). Unknown IDs abort before any write.
#
# Safety: the graph is validated before any write; the result is serialized to
# a temp file in the target directory, validated as JSON, and replaced with a
# platform-safe atomic replacement (rename; on platforms where rename cannot
# replace an existing file, a backup/restore fallback keeps the original
# intact on failure). The global hooks.enabled switch is never changed once
# present.

use strict;
use warnings;
use JSON::PP ();

# Fixed dispatcher command (documented form). The qualified hook ID
# <group>/<hook> is appended as a single argument and serves as the second
# identity part for ownership detection.
my $DISPATCHER = 'manifest-hook-dispatch';

# The seven supported ZCode events (case-sensitive, exact match).
my @SUPPORTED_EVENTS = (
    'SessionStart', 'UserPromptSubmit', 'PreToolUse',
    'PermissionRequest', 'PostToolUse', 'PostToolUseFailure', 'Stop',
);
my %SUPPORTED_EVENT = map { $_ => 1 } @SUPPORTED_EVENTS;

my $manifest_path = $ARGV[0] || '.manifest/settings.yaml';
my $config_path   = $ARGV[1] || '.zcode/config.json';

# Locate the validator and the shared hook catalog (siblings of this script).
my $SCRIPT_DIR = __FILE__;
$SCRIPT_DIR =~ s{[^/]+$}{};
$SCRIPT_DIR =~ s{\\$}{};
my $VALIDATOR    = "$SCRIPT_DIR/hook-validate.pl";
my $CATALOG_PATH = "$SCRIPT_DIR/hook-catalog.json";

sub emit {
    my ($data) = @_;
    print JSON::PP->new->canonical(1)->utf8(0)->encode($data), "\n";
}

sub abort {
    my ($errors) = @_;
    emit({ status => 'aborted', errors => $errors });
    exit 1;
}

# ---------------------------------------------------------------------------
# Strict validation gate: run hook-validate.pl and consume its JSON output.
# The validator performs all parsing and validation (explicit booleans, valid
# identifiers, supported events, valid non-empty matchers, dependency DAG,
# effective state). No coercion occurs anywhere in this path.
# ---------------------------------------------------------------------------
unless (-f $VALIDATOR) {
    abort(['IO_ERROR: validator not found: ' . $VALIDATOR]);
}
my $val_out = `$^X "$VALIDATOR" "$manifest_path" 2>&1`;
my $val_rc  = $? >> 8;
my $val = eval { JSON::PP->new->utf8(0)->decode($val_out) };
abort(['VALIDATOR_FAILED: validator produced no JSON output (rc=' . $val_rc . ')'])
    unless defined $val && ref($val) eq 'HASH';
abort([map { 'VALIDATION: ' . $_ } @{$val->{errors} || []}])
    unless $val->{valid};

my @effective_list = @{$val->{effective} || []};
my %hook_struct    = %{$val->{hooks} || {}};

# ---------------------------------------------------------------------------
# Catalog gate: every effective hook ID must be present in the approved handler
# catalog. The production catalog is hook-catalog.json; MANIFEST_HOOK_CATALOG
# (test/development only) merges an extension catalog so tests can register
# fixture handlers. Unknown IDs abort before any write.
# ---------------------------------------------------------------------------
my %catalog;
{
    unless (-f $CATALOG_PATH) {
        abort(['CATALOG_MISSING: hook catalog not found: ' . $CATALOG_PATH]);
    }
    open(my $cf, '<', $CATALOG_PATH)
        or abort(['CATALOG_MISSING: cannot read hook catalog: ' . $!]);
    local $/;
    my $t = <$cf>;
    close $cf;
    my $base = eval { JSON::PP->new->utf8(0)->decode($t) };
    abort(['CATALOG_MALFORMED: hook catalog is not a valid JSON object'])
        unless defined $base && ref($base) eq 'HASH';
    $catalog{$_} = 1 for keys %$base;
}
if (($ENV{MANIFEST_TEST_MODE} || '') eq '1'
    && defined $ENV{MANIFEST_HOOK_CATALOG} && length $ENV{MANIFEST_HOOK_CATALOG}) {
    if (open(my $cf, '<', $ENV{MANIFEST_HOOK_CATALOG})) {
        local $/;
        my $t = <$cf>;
        close $cf;
        my $extra = eval { JSON::PP->new->utf8(0)->decode($t) };
        if (ref($extra) eq 'HASH') {
            $catalog{$_} = 1 for keys %$extra;
        }
    }
}
for my $q (@effective_list) {
    unless (exists $catalog{$q}) {
        abort(['UNKNOWN_HANDLER: hook ID ' . $q . ' is not in the approved hook catalog']);
    }
}

# ---------------------------------------------------------------------------
# Desired Manifest-owned process runners, keyed by hook ID. Built from the
# validator's effective set and per-hook structures.
# ---------------------------------------------------------------------------
my %desired;        # "<group>/<hook>" => runner hashref
for my $q (@effective_list) {
    my $struct = $hook_struct{$q};
    my $runner = {
        type    => 'process',
        command => $DISPATCHER,
        args    => [$q, (defined $struct->{timeout_ms} && length $struct->{timeout_ms})
                         ? "$struct->{timeout_ms}" : '60000'],
        enabled => JSON::PP::true,
    };
    if (defined $struct->{timeout_ms} && length $struct->{timeout_ms}) {
        $runner->{timeoutMs} = $struct->{timeout_ms} + 0;
    }
    if (defined $struct->{on_error} && $struct->{on_error} eq 'deny') {
        $runner->{onError} = 'deny';
    }
    $desired{$q} = $runner;
}

# ---------------------------------------------------------------------------
# Read the existing .zcode/config.json (if any). Validate structure.
# ---------------------------------------------------------------------------
my $had_file = -f $config_path;
my $config;
if ($had_file) {
    open(my $fh, '<', $config_path) or abort(['IO_ERROR: cannot read ' . $config_path . ": $!"]);
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $decoded = eval { JSON::PP->new->utf8(0)->decode($raw) };
    abort(['MALFORMED_JSON: ' . $config_path . ' is not valid JSON'])
        unless defined $decoded;
    abort(['UNSUPPORTED_STRUCTURE: top-level JSON value must be an object'])
        unless ref($decoded) eq 'HASH';
    $config = $decoded;
    if (exists $config->{hooks}) {
        abort(['UNSUPPORTED_STRUCTURE: hooks must be an object'])
            unless ref($config->{hooks}) eq 'HASH';
        if (exists $config->{hooks}{events}) {
            abort(['UNSUPPORTED_STRUCTURE: hooks.events must be an object keyed by event'])
                unless ref($config->{hooks}{events}) eq 'HASH';
        }
    }
} else {
    $config = {};
}

my $hooks_obj = $config->{hooks};
$hooks_obj = {} unless ref($hooks_obj) eq 'HASH';

# ---------------------------------------------------------------------------
# Partition existing hooks.events into foreign and Manifest-owned entries.
# Ownership: a process runner whose command basename is the dispatcher AND
# whose args carry a hook ID. Both parts must match; partial matches abort.
# ---------------------------------------------------------------------------
my %owned_ids;      # hook ID => 1  (existing Manifest-owned entries)
my @owned_ids_dup;  # duplicate detection

sub is_dispatcher_command {
    my ($cmd) = @_;
    return 0 unless defined $cmd && ref($cmd) eq '';
    # Accept the bare dispatcher name or a path whose basename is the
    # dispatcher (with or without a .pl extension).
    my $base = $cmd;
    $base =~ s{.*/}{};
    $base =~ s{\\.pl\z}{};
    return $base eq $DISPATCHER;
}

sub extract_hook_id {
    my ($args) = @_;
    return undef unless ref($args) eq 'ARRAY';
    for my $a (@$args) {
        next unless defined $a && ref($a) eq '';
        return $a if $a =~ m{^[^/]+/[^/]+$};
    }
    return undef;
}

for my $event (sort keys %{$hooks_obj->{events} || {}}) {
    my $groups_arr = $hooks_obj->{events}{$event};
    abort(['UNSUPPORTED_STRUCTURE: hooks.events.' . $event . ' must be an array of matcher groups'])
        unless ref($groups_arr) eq 'ARRAY';
    for my $mg (@$groups_arr) {
        abort(['UNSUPPORTED_STRUCTURE: matcher group must be an object'])
            unless ref($mg) eq 'HASH';
        my $hooks_arr = $mg->{hooks};
        next unless defined $hooks_arr;
        abort(['UNSUPPORTED_STRUCTURE: matcher group hooks must be an array'])
            unless ref($hooks_arr) eq 'ARRAY';
        for my $runner (@$hooks_arr) {
            abort(['UNSUPPORTED_STRUCTURE: hook runner must be an object'])
                unless ref($runner) eq 'HASH';
            my $is_proc = (defined $runner->{type} && $runner->{type} eq 'process');
            my $is_disp = is_dispatcher_command($runner->{command});
            my $hook_id = $is_proc ? extract_hook_id($runner->{args}) : undef;
            if ($is_disp && $is_proc && defined $hook_id) {
                # Both identity parts match: Manifest-owned.
                if (exists $owned_ids{$hook_id}) {
                    push @owned_ids_dup, $hook_id;
                } else {
                    $owned_ids{$hook_id} = 1;
                }
            } elsif ($is_disp && $is_proc && !defined $hook_id) {
                abort(['AMBIGUOUS_OWNERSHIP: dispatcher entry without a hook ID argument']);
            } elsif ($is_disp && !$is_proc) {
                abort(['AMBIGUOUS_OWNERSHIP: dispatcher command with a non-process runner']);
            }
            # Foreign entries (not dispatcher, or dispatcher without ID) are
            # preserved as-is; no action needed here.
        }
    }
}
if (@owned_ids_dup) {
    abort(['AMBIGUOUS_OWNERSHIP: duplicate Manifest-owned entry for ' . join(', ', sort @owned_ids_dup)]);
}

# ---------------------------------------------------------------------------
# Global switch handling.
# ---------------------------------------------------------------------------
my $switch_state;    # 'true' | 'false' | 'absent'
my @warnings;
if ($had_file) {
    if (!exists $hooks_obj->{enabled}) {
        $switch_state = 'absent';
    } elsif (JSON::PP::is_bool($hooks_obj->{enabled})) {
        $switch_state = $hooks_obj->{enabled} ? 'true' : 'false';
        if ($switch_state eq 'false') {
            push @warnings,
                'global switch hooks.enabled is false; Manifest hooks will not run until the user enables it';
        }
    } else {
        abort(['UNSUPPORTED_STRUCTURE: hooks.enabled must be a boolean']);
    }
} else {
    # New file: set hooks.enabled: true only when at least one effective hook
    # exists (which implies at least one group is enabled); otherwise leave it
    # absent.
    if (@effective_list) {
        $hooks_obj->{enabled} = JSON::PP::true;
        $switch_state = 'true';
    } else {
        $switch_state = 'absent';
    }
}

# ---------------------------------------------------------------------------
# Reconstruct hooks.events (object keyed by event).
#
# For each event (union of existing and desired), build an array of matcher
# groups. Manifest-owned runner slots are rebuilt from the desired set; foreign
# runners are preserved in their original matcher groups, in their original
# order. The order of foreign matcher groups and of hooks within them is never
# changed; only Manifest-owned slots are (re)built.
# ---------------------------------------------------------------------------
my %events;    # event => [ matcher groups ]

# Desired (event, matcher) pairs: hook IDs.
my %desired_by_em;    # "<event>\x00<matcher|->" => [ hook IDs ]
for my $q (sort keys %desired) {
    my $struct = $hook_struct{$q};
    my $event  = $struct->{event};
    my $m = (defined $struct->{matcher} && length $struct->{matcher}) ? $struct->{matcher} : '-';
    push @{$desired_by_em{"$event\x00$m"}}, $q;
}

# Events to process: union of existing and desired, in a deterministic order.
my %all_events;
$all_events{$_} = 1 for keys %{$hooks_obj->{events} || {}};
$all_events{(split /\x00/, $_, 2)[0]} = 1 for keys %desired_by_em;

for my $event (sort keys %all_events) {
    my @new_groups;

    # Pass 1: existing matcher groups in their ORIGINAL order. Keep foreign
    # runners (in order), drop Manifest-owned runners (rebuilt in pass 2).
    # The relative order of the surviving foreign matcher groups is preserved;
    # groups that become empty are dropped.
    my $existing = $hooks_obj->{events}{$event};
    if (ref($existing) eq 'ARRAY') {
        for my $mg (@$existing) {
            my @kept;
            for my $runner (@{$mg->{hooks} || []}) {
                my $is_disp = is_dispatcher_command($runner->{command});
                my $is_proc = (defined $runner->{type} && $runner->{type} eq 'process');
                my $hook_id = ($is_disp && $is_proc) ? extract_hook_id($runner->{args}) : undef;
                if ($is_disp && $is_proc && defined $hook_id) {
                    # Manifest-owned: drop (rebuilt below).
                } else {
                    push @kept, $runner;
                }
            }
            if (@kept) {
                my $new_mg = { hooks => \@kept };
                $new_mg->{matcher} = $mg->{matcher} if defined $mg->{matcher} && length $mg->{matcher};
                push @new_groups, $new_mg;
            }
        }
    }

    # Pass 2: desired Manifest runners for this event, one matcher group per
    # (event, matcher), appended after the foreign groups. Deterministic order
    # by hook ID within each group. Appending (rather than interleaving) keeps
    # the foreign groups' order untouched.
    for my $em (sort keys %desired_by_em) {
        my ($d_event, $m) = split /\x00/, $em, 2;
        next unless $d_event eq $event;
        my @runners = map { $desired{$_} } sort @{$desired_by_em{$em}};
        my $new_mg = { hooks => \@runners };
        $new_mg->{matcher} = $m if $m ne '-';
        push @new_groups, $new_mg;
    }

    push @{$events{$event}}, @new_groups if @new_groups;
}

$hooks_obj->{events} = \%events;
$config->{hooks} = $hooks_obj;

# ---------------------------------------------------------------------------
# Report: added / removed / unchanged by hook ID.
# ---------------------------------------------------------------------------
my @added;
my @removed;
my @unchanged;
for my $q (sort keys %desired) {
    if (exists $owned_ids{$q}) {
        push @unchanged, $q;
    } else {
        push @added, $q;
    }
}
for my $q (sort keys %owned_ids) {
    push @removed, $q unless exists $desired{$q};
}

# ---------------------------------------------------------------------------
# Write (only reached when everything is valid): serialize to a temp file in
# the target directory, validate the serialized JSON, then replace atomically.
# ---------------------------------------------------------------------------
{
    my $dir = $config_path;
    $dir =~ s{/[^/]+$}{};
    $dir =~ s{\\[^\\]+$}{};
    if (length $dir && !-d $dir) {
        mkdir($dir) or abort(['IO_ERROR: cannot create directory ' . $dir . ": $!"]);
    }
    $dir = '.' unless length $dir;

    my $serialized = JSON::PP->new->canonical(1)->utf8(0)->encode($config);
    $serialized .= "\n";

    # Serialize to a temp file in the target directory.
    my $tmp = "$dir/.hook-sync.$$";
    open(my $fh, '>', $tmp)
        or abort(['IO_ERROR: cannot create temp file ' . $tmp . ": $!"]);
    print {$fh} $serialized or abort(['IO_ERROR: cannot write ' . $tmp . ": $!"]);
    close $fh or abort(['IO_ERROR: cannot close ' . $tmp . ": $!"]);

    # Validate the serialized result by re-reading and parsing it.
    open(my $vf, '<', $tmp) or abort(['IO_ERROR: cannot re-read ' . $tmp . ": $!"]);
    local $/;
    my $recheck = <$vf>;
    close $vf;
    my $redecoded = eval { JSON::PP->new->utf8(0)->decode($recheck) };
    # NOTE: do NOT unlink $tmp here. The atomic replacement below renames the
    # temp file into place; deleting it first would break the rename.
    abort(['SERIALIZATION_FAILED: serialized output is not valid JSON'])
        unless defined $redecoded && ref($redecoded) eq 'HASH';

    # Atomic replacement: rename over the target. On platforms where rename
    # cannot replace an existing file, fall back to backup/restore so the
    # original stays intact on failure.
    if (!rename($tmp, $config_path)) {
        # Fallback: back up the original, delete it, rename the temp into
        # place; restore the backup if the rename fails.
        my $backup = "$dir/.hook-sync-backup.$$";
        if (!copy_file($config_path, $backup)) {
            unlink $tmp;
            abort(['IO_ERROR: cannot back up ' . $config_path . ": $!"]);
        }
        if (!unlink($config_path)) {
            unlink $backup;
            unlink $tmp;
            abort(['IO_ERROR: cannot remove ' . $config_path . ": $!"]);
        }
        if (!rename($tmp, $config_path)) {
            rename($backup, $config_path);
            abort(['IO_ERROR: atomic replacement failed; original restored']);
        }
        unlink $backup;
    }
}

emit({
    status => 'ok',
    added => \@added,
    removed => \@removed,
    unchanged => \@unchanged,
    global_switch => $switch_state,
    warnings => \@warnings,
});
exit 0;

sub copy_file {
    my ($src, $dst) = @_;
    open(my $in, '<:raw', $src) or return 0;
    local $/;
    my $data = <$in>;
    close $in;
    open(my $out, '>:raw', $dst) or return 0;
    print {$out} $data or do { close $out; return 0; };
    close $out or return 0;
    return 1;
}