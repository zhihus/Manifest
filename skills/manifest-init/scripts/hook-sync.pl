#!/usr/bin/env perl
# hook-sync.pl — safe ZCode workspace-hook synchronizer.
#
# Reads the `hooks:` section of .manifest/manifest.yaml, validates the
# dependency graph, and synchronizes the effective hook set into the
# Manifest-owned entries of .zcode/config.json.
#
# Usage:  hook-sync.pl [manifest.yaml] [config.json]
#         defaults: .manifest/manifest.yaml  .zcode/config.json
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
# properties are preserved.
#
# Schema (native ZCode workspace hooks): hooks.events is an object keyed by
# event name; each value is an array of matcher groups; each matcher group is
# { matcher?, hooks: [...] }. Each process runner uses the supported fields
# type/command/args/enabled and, when configured, timeoutMs and onError.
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

my $manifest_path = $ARGV[0] || '.manifest/manifest.yaml';
my $config_path   = $ARGV[1] || '.zcode/config.json';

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
# Read and parse the `hooks:` section (line-based). Captures enabled, event,
# matcher, on_error, timeout_ms, and depends_on for every hook.
# ---------------------------------------------------------------------------
my $text;
{
    if (!-f $manifest_path) {
        abort(['IO_ERROR: file not found: ' . $manifest_path]);
    }
    open(my $fh, '<', $manifest_path) or abort(['IO_ERROR: cannot read ' . $manifest_path . ": $!"]);
    local $/;
    $text = <$fh>;
    close $fh;
}

my %groups;      # group => { enabled => 0|1, hooks => { hook => {...} } }
my @parse_errors;
my $in_hooks = 0;
my $cur_group;
my $cur_hook;
my $in_dep_block = 0;

sub parse_bool {
    my ($v) = @_;
    return 1 if defined $v && lc($v) eq 'true';
    return 0 if defined $v && lc($v) eq 'false';
    return undef;
}

# Strip a single pair of surrounding matching quotes from a scalar value.
sub unquote {
    my ($v) = @_;
    return $v unless defined $v;
    return $1 if $v =~ /^"(.*)"$/s;
    return $1 if $v =~ /^'(.*)'$/s;
    return $v;
}

sub parse_dep_list {
    my ($val) = @_;
    if (defined $val && $val =~ /^\[(.*)\]$/) {
        my $inner = $1;
        return [] if $inner =~ /^\s*$/;
        my @items;
        for my $part (split /,/, $inner) {
            $part =~ s/^\s+|\s+$//g;
            push @items, $part if length $part;
        }
        return \@items;
    }
    return undef; # empty value -> block list follows
}

for my $raw (split /\n/, $text) {
    my $line = $raw;
    $line =~ s/\r$//;
    next if $line =~ /^\s*$/;
    next if $line =~ /^\s*#/;

    my ($ws, $rest) = ($line =~ /^(\s*)(.*)$/);
    $ws =~ s/\t/    /g;
    my $ind = length $ws;
    my $level = int($ind / 2);

    if ($rest =~ /^-\s*(.*)$/) {
        if ($in_dep_block && $level == 6 && defined $cur_group && defined $cur_hook) {
            my $item = $1;
            $item =~ s/\s+#.*$//;
            $item =~ s/^\s+|\s+$//g;
            push @{$groups{$cur_group}{hooks}{$cur_hook}{depends_on}}, $item if length $item;
        }
        next;
    }

    my ($key, $val);
    if ($rest =~ /^([^:\s][^:]*?)\s*:\s*(.*)$/) {
        $key = $1;
        $val = $2;
        $val =~ s/\s+#.*$//;
        $val =~ s/^\s+|\s+$//g;
    } else {
        push @parse_errors, "PARSE_ERROR: unrecognized line: $rest";
        next;
    }

    if (!$in_hooks) {
        if ($level == 0 && $key eq 'hooks') {
            $in_hooks = 1;
        }
        next;
    }

    if ($level == 0) {
        $in_hooks = 0;
        next;
    }

    if ($level == 1) {
        if ($key ne 'groups') {
            push @parse_errors, "PARSE_ERROR: expected 'groups:' under hooks:, got '$key'";
        }
        next;
    }

    if ($level == 2) {
        $cur_group = $key;
        $cur_hook = undef;
        $in_dep_block = 0;
        $groups{$cur_group} = { enabled => 0, hooks => {} };
        next;
    }

    if ($level == 3) {
        if (!defined $cur_group) {
            push @parse_errors, "PARSE_ERROR: group field '$key' outside any group";
            next;
        }
        if ($key eq 'enabled') {
            my $b = parse_bool($val);
            $groups{$cur_group}{enabled} = defined $b ? $b : 0;
        } elsif ($key eq 'hooks') {
            # entering the group's hooks; nothing to store
        } else {
            push @parse_errors, "PARSE_ERROR: unknown group field '$key' in group '$cur_group'";
        }
        next;
    }

    if ($level == 4) {
        if (!defined $cur_group) {
            push @parse_errors, "PARSE_ERROR: hook '$key' outside any group";
            next;
        }
        $cur_hook = $key;
        $in_dep_block = 0;
        $groups{$cur_group}{hooks}{$cur_hook} = {
            enabled => 0,
            event => undef,
            matcher => undef,
            on_error => undef,
            timeout_ms => undef,
            depends_on => [],
        };
        next;
    }

    if ($level == 5) {
        if (!defined $cur_group || !defined $cur_hook) {
            push @parse_errors, "PARSE_ERROR: hook field '$key' outside any hook";
            next;
        }
        my $hook = $groups{$cur_group}{hooks}{$cur_hook};
        if ($key eq 'enabled') {
            my $b = parse_bool($val);
            $hook->{enabled} = defined $b ? $b : 0;
        } elsif ($key eq 'event') {
            my $e = unquote($val);
            $hook->{event} = (defined $e && length $e) ? $e : undef;
        } elsif ($key eq 'matcher') {
            my $m = unquote($val);
            $hook->{matcher} = (defined $m && length $m) ? $m : undef;
        } elsif ($key eq 'on_error') {
            my $o = unquote($val);
            $hook->{on_error} = (defined $o && length $o) ? $o : undef;
        } elsif ($key eq 'timeout_ms') {
            $hook->{timeout_ms} = $val;
        } elsif ($key eq 'depends_on') {
            my $list = parse_dep_list($val);
            if (defined $list) {
                $hook->{depends_on} = $list;
                $in_dep_block = 0;
            } else {
                $hook->{depends_on} = [];
                $in_dep_block = 1;
            }
        } else {
            push @parse_errors, "PARSE_ERROR: unknown hook field '$key' in hook '$cur_group/$cur_hook'";
        }
        next;
    }

    push @parse_errors, "PARSE_ERROR: unexpected line at indent $ind: $rest";
}

if (@parse_errors) {
    abort(\@parse_errors);
}

# ---------------------------------------------------------------------------
# Build the graph and validate (duplicates, unknown deps, missing groups,
# cycles, unsupported events, invalid matchers, invalid on_error, invalid
# timeout_ms).
# ---------------------------------------------------------------------------
my @all_hooks;
my %by_bare;
my %by_qualified;
my %deps;
my %group_of;
my %hook_enabled;
my %group_enabled;
my @errors;

for my $g (sort keys %groups) {
    $group_enabled{$g} = $groups{$g}{enabled} ? 1 : 0;
    for my $h (sort keys %{$groups{$g}{hooks}}) {
        my $q = "$g/$h";
        push @all_hooks, $q;
        $by_bare{$h} = $q if !exists $by_bare{$h};
        $by_qualified{$q} = 1;
        $deps{$q} = $groups{$g}{hooks}{$h}{depends_on};
        $group_of{$q} = $g;
        $hook_enabled{$q} = $groups{$g}{hooks}{$h}{enabled} ? 1 : 0;
    }
}

{
    my %seen;
    for my $g (sort keys %groups) {
        for my $h (sort keys %{$groups{$g}{hooks}}) {
            if (exists $seen{$h}) {
                push @errors, "DUPLICATE_ID: hook id '$h' is defined in more than one group";
            } else {
                $seen{$h} = 1;
            }
        }
    }
}

my %resolved_deps;
for my $q (sort keys %deps) {
    my @resolved;
    for my $d (@{$deps{$q}}) {
        if ($d =~ m{^([^/]+)/(.+)$}) {
            my ($dg, $dh) = ($1, $2);
            if (!exists $groups{$dg}) {
                push @errors, "MISSING_GROUP: hook '$q' depends on group '$dg' which is not defined";
                next;
            }
            my $target = "$dg/$dh";
            if (!exists $by_qualified{$target}) {
                push @errors, "UNKNOWN_DEPENDENCY: hook '$q' depends on unknown hook '$d'";
                next;
            }
            push @resolved, $target;
        } else {
            if (!exists $by_bare{$d}) {
                push @errors, "UNKNOWN_DEPENDENCY: hook '$q' depends on unknown hook '$d'";
                next;
            }
            push @resolved, $by_bare{$d};
        }
    }
    $resolved_deps{$q} = \@resolved;
}

# Field validation: events, matchers, on_error, timeout_ms.
for my $q (sort keys %by_qualified) {
    my ($g, $h) = split m{/}, $q, 2;
    my $hook = $groups{$g}{hooks}{$h};

    # event: required, must be a supported event.
    if (!defined $hook->{event} || !length $hook->{event}) {
        push @errors, "MISSING_EVENT: hook '$q' has no event field";
    } elsif (!exists $SUPPORTED_EVENT{$hook->{event}}) {
        push @errors, "UNSUPPORTED_EVENT: hook '$q' uses unsupported event '$hook->{event}'";
    }

    # matcher: optional; when supplied must be a valid non-empty value.
    if (defined $hook->{matcher} && length $hook->{matcher}) {
        if ($hook->{matcher} =~ /^[A-Za-z0-9_|]+$/) {
            # name-list matcher: at least one non-empty name.
            my @names = grep { length } split /\|/, $hook->{matcher};
            push @errors, "INVALID_MATCHER: hook '$q' matcher '$hook->{matcher}' has no names"
                unless @names;
        } else {
            # regex matcher: must compile.
            my $ok = eval { my $re = qr{$hook->{matcher}}; 1 };
            push @errors, "INVALID_MATCHER: hook '$q' matcher '$hook->{matcher}' is not a valid regular expression"
                unless $ok;
        }
    }

    # on_error: optional; when supplied must be allow or deny.
    if (defined $hook->{on_error} && length $hook->{on_error}) {
        if ($hook->{on_error} ne 'allow' && $hook->{on_error} ne 'deny') {
            push @errors, "UNSUPPORTED_ON_ERROR: hook '$q' on_error must be 'allow' or 'deny', got '$hook->{on_error}'";
        } elsif ($hook->{on_error} eq 'deny'
                 && (defined $hook->{event} && $hook->{event} ne 'PreToolUse')) {
            push @errors, "UNSUPPORTED_ON_ERROR: hook '$q' on_error 'deny' applies only to PreToolUse";
        }
    }

    # timeout_ms: optional; when supplied must be a positive integer.
    if (defined $hook->{timeout_ms} && length $hook->{timeout_ms}) {
        if ($hook->{timeout_ms} !~ /^\d+$/ || $hook->{timeout_ms} < 1) {
            push @errors, "INVALID_TIMEOUT: hook '$q' timeout_ms must be a positive integer, got '$hook->{timeout_ms}'";
        }
    }
}

if (@errors) {
    abort(\@errors);
}

# Cycle detection (DFS).
my %state;
my @stack;
my $cycle;

sub dfs {
    my ($q) = @_;
    $state{$q} = 1;
    push @stack, $q;
    for my $d (@{$resolved_deps{$q}}) {
        if (!exists $state{$d}) {
            dfs($d);
        } elsif ($state{$d} == 1) {
            my $idx;
            for my $i (0 .. $#stack) {
                if ($stack[$i] eq $d) { $idx = $i; last; }
            }
            my @path = (@stack[$idx .. $#stack], $d);
            $cycle = join(' -> ', @path);
            return 1;
        }
    }
    pop @stack;
    $state{$q} = 2;
    return 0;
}

for my $q (sort keys %resolved_deps) {
    if (!exists $state{$q}) {
        if (dfs($q)) { last; }
    }
}

if ($cycle) {
    abort(["CYCLE: dependency cycle detected: $cycle"]);
}

# ---------------------------------------------------------------------------
# Effective-state resolver:
# effective(h) = group(h).enabled AND hook(h).enabled
#                AND all(effective(d) for d in deps(h))
# ---------------------------------------------------------------------------
my %effective;

sub is_effective {
    my ($q) = @_;
    return 1 if exists $effective{$q} && $effective{$q};
    return 0 if exists $effective{$q};
    my $g = $group_of{$q};
    my $ok = $group_enabled{$g} && $hook_enabled{$q};
    if ($ok) {
        for my $d (@{$resolved_deps{$q}}) {
            if (!is_effective($d)) { $ok = 0; last; }
        }
    }
    $effective{$q} = $ok ? 1 : 0;
    return $ok ? 1 : 0;
}

my @effective_list;
for my $q (sort @all_hooks) {
    push @effective_list, $q if is_effective($q);
}

# ---------------------------------------------------------------------------
# Desired Manifest-owned process runners, keyed by hook ID.
# ---------------------------------------------------------------------------
my %desired;        # "<group>/<hook>" => runner hashref
for my $q (@effective_list) {
    my ($g, $h) = split m{/}, $q, 2;
    my $hook = $groups{$g}{hooks}{$h};

    my $runner = {
        type => 'process',
        command => $DISPATCHER,
        args => [$q],
        enabled => JSON::PP::true,
    };
    if (defined $hook->{timeout_ms} && length $hook->{timeout_ms}) {
        $runner->{timeoutMs} = $hook->{timeout_ms} + 0;
    }
    if (defined $hook->{on_error} && $hook->{on_error} eq 'deny') {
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
    # New file: set hooks.enabled: true only when at least one Manifest
    # group is explicitly enabled; otherwise leave it absent.
    my $any_group_enabled = 0;
    for my $g (keys %groups) {
        $any_group_enabled = 1 if $groups{$g}{enabled};
    }
    if ($any_group_enabled) {
        $hooks_obj->{enabled} = JSON::PP::true;
        $switch_state = 'true';
    } else {
        $switch_state = 'absent';
    }
}

# ---------------------------------------------------------------------------
# Reconstruct hooks.events (object keyed by event).
#
# For each event (union of existing and desired), build a deterministic array
# of matcher groups. Manifest-owned runner slots are rebuilt from the desired
# set; foreign runners are preserved in their original matcher groups.
# ---------------------------------------------------------------------------
my %events;    # event => [ matcher groups ]

# Index existing matcher groups by (event, matcher) so we can preserve
# foreign runners and locate Manifest-owned slots.
my %existing_by_em;    # "<event>\x00<matcher|->" => [ matcher groups ]
for my $event (sort keys %{$hooks_obj->{events} || {}}) {
    my $groups_arr = $hooks_obj->{events}{$event};
    for my $mg (@$groups_arr) {
        my $m = (defined $mg->{matcher} && length $mg->{matcher}) ? $mg->{matcher} : '-';
        push @{$existing_by_em{"$event\x00$m"}}, $mg;
    }
}

# Desired (event, matcher) pairs.
my %desired_by_em;    # "<event>\x00<matcher|->" => [ hook IDs ]
for my $q (sort keys %desired) {
    my ($g, $h) = split m{/}, $q, 2;
    my $hook = $groups{$g}{hooks}{$h};
    my $event = $hook->{event};
    my $m = (defined $hook->{matcher} && length $hook->{matcher}) ? $hook->{matcher} : '-';
    push @{$desired_by_em{"$event\x00$m"}}, $q;
}

# Union of (event, matcher) keys.
my %em_keys;
$em_keys{$_} = 1 for keys %existing_by_em;
$em_keys{$_} = 1 for keys %desired_by_em;

for my $em (sort keys %em_keys) {
    my ($event, $m) = split /\x00/, $em, 2;
    my @new_groups;

    # Existing matcher groups for this (event, matcher): preserve foreign
    # runners, drop Manifest-owned runners (they will be rebuilt).
    for my $mg (@{$existing_by_em{$em} || []}) {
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

    # Desired Manifest runners for this (event, matcher): add as a single
    # matcher group (deterministic order by hook ID).
    if (exists $desired_by_em{$em}) {
        my @runners = map { $desired{$_} } sort @{$desired_by_em{$em}};
        my $new_mg = { hooks => \@runners };
        $new_mg->{matcher} = $m if $m ne '-';
        push @new_groups, $new_mg;
    }

    # Sort matcher groups deterministically: by matcher (absent first), then
    # by the first hook ID.
    @new_groups = sort {
        my $ma = (defined $a->{matcher} ? $a->{matcher} : '');
        my $mb = (defined $b->{matcher} ? $b->{matcher} : '');
        $ma cmp $mb
            || first_hook_id($a) cmp first_hook_id($b);
    } @new_groups;

    push @{$events{$event}}, @new_groups if @new_groups;
}

sub first_hook_id {
    my ($mg) = @_;
    my $hooks = $mg->{hooks} || [];
    for my $r (@$hooks) {
        my $id = extract_hook_id($r->{args});
        return $id if defined $id;
    }
    return '';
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