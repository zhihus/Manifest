#!/usr/bin/env perl
# hook-sync.pl — safe ZCode workspace-hook synchronizer (FR 2.2).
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
# Ownership: an entry is Manifest-owned iff it has
# manifestOwner == "manifest". Entries that carry manifestHookId without
# manifestOwner are ambiguous and abort the sync. All foreign entries and
# all unrelated top-level properties are preserved.
#
# Dispatcher command (fixed, documented form):
#   manifest-hook-dispatch <group>/<hook>
# The dispatcher resolves the qualified hook ID to its handler; the hook
# ID also serves as a secondary identity check for the entry.
#
# Safety: the graph is validated before any write; malformed or
# unsupported config.json aborts without writing; the global
# hooks.enabled switch is never changed once present.

use strict;
use warnings;
use JSON::PP ();

# Fixed dispatcher command prefix (see header). The qualified hook ID
# <group>/<hook> is appended as a single argument.
my $DISPATCHER = 'manifest-hook-dispatch';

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
# Read and parse the `hooks:` section (line-based, mirrors hook-validate.pl;
# additionally captures `on_error` for blocking PreToolUse hooks).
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
my %hook_ids;    # bare hook id => 1  (across all groups)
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
            on_error => undef,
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
            $hook->{event} = $val;
        } elsif ($key eq 'on_error') {
            $hook->{on_error} = $val;
        } elsif ($key eq 'depends_on') {
            my $list = parse_dep_list($val);
            if (defined $list) {
                $hook->{depends_on} = $list;
                $in_dep_block = 0;
            } else {
                $hook->{depends_on} = [];
                $in_dep_block = 1;
            }
        }
        # Other hook fields (matcher, ...) are ignored for synchronization.
        next;
    }

    push @parse_errors, "PARSE_ERROR: unexpected line at indent $ind: $rest";
}

if (@parse_errors) {
    abort(\@parse_errors);
}

# ---------------------------------------------------------------------------
# Build the graph and validate (same rules as hook-validate.pl).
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
# Desired Manifest-owned ZCode entries from the effective set.
# ---------------------------------------------------------------------------
my %desired;        # "<group>/<hook>" => entry hashref
for my $q (@effective_list) {
    my ($g, $h) = split m{/}, $q, 2;
    my $hook = $groups{$g}{hooks}{$h};

    # Catalog check: only hook IDs defined in the `hooks:` section may be
    # registered. (Trivially true here; kept as a defensive guard so a
    # future catalog change cannot silently register unknown handlers.)
    abort(["UNKNOWN_HANDLER: effective hook '$q' is not in the handler catalog"])
        unless exists $by_qualified{$q};

    abort(["MISSING_EVENT: hook '$q' has no event field"])
        unless defined $hook->{event} && length $hook->{event};

    my $entry = {
        event => $hook->{event},
        runner => 'process',
        command => "$DISPATCHER $q",
        manifestOwner => 'manifest',
        manifestHookId => $q,
    };
    if ($hook->{event} eq 'PreToolUse'
        && defined $hook->{on_error} && $hook->{on_error} eq 'deny') {
        $entry->{onError} = 'deny';
    }
    $desired{$q} = $entry;
}

# ---------------------------------------------------------------------------
# Read the existing .zcode/config.json (if any).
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
            abort(['UNSUPPORTED_STRUCTURE: hooks.events must be an array'])
                unless ref($config->{hooks}{events}) eq 'ARRAY';
        }
    }
} else {
    $config = {};
}

my $hooks_obj = $config->{hooks};
$hooks_obj = {} unless ref($hooks_obj) eq 'HASH';

# ---------------------------------------------------------------------------
# Partition existing hooks.events into foreign and Manifest-owned entries.
# ---------------------------------------------------------------------------
my @foreign;
my %owned_ids;      # manifestHookId of existing Manifest-owned entries
for my $e (@{$hooks_obj->{events} || []}) {
    abort(['UNSUPPORTED_STRUCTURE: hooks.events entries must be objects'])
        unless ref($e) eq 'HASH';
    if (exists $e->{manifestHookId} && !exists $e->{manifestOwner}) {
        abort(['AMBIGUOUS_OWNERSHIP: entry has manifestHookId without manifestOwner']);
    }
    if (exists $e->{manifestOwner} && $e->{manifestOwner} eq 'manifest') {
        my $id = $e->{manifestHookId};
        abort(['AMBIGUOUS_OWNERSHIP: manifest-owned entry without manifestHookId'])
            unless defined $id && ref($id) eq '';
        abort(['AMBIGUOUS_OWNERSHIP: duplicate manifest-owned entry for ' . $id])
            if exists $owned_ids{$id};
        $owned_ids{$id} = 1;
    } else {
        push @foreign, $e;
    }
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
# Build the new events array: foreign entries (original order) followed by
# the desired Manifest entries (sorted by hook ID for determinism).
# ---------------------------------------------------------------------------
my @new_events = @foreign;
push @new_events, map { $desired{$_} } sort keys %desired;
$hooks_obj->{events} = \@new_events;
$config->{hooks} = $hooks_obj;

# ---------------------------------------------------------------------------
# Report: added / removed / unchanged by manifestHookId.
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
# Write (only reached when everything is valid).
# ---------------------------------------------------------------------------
{
    my $dir = $config_path;
    $dir =~ s{/[^/]+$}{};
    if (length $dir && !-d $dir) {
        mkdir($dir) or abort(['IO_ERROR: cannot create directory ' . $dir . ": $!"]);
    }
    open(my $fh, '>', $config_path)
        or abort(['IO_ERROR: cannot write ' . $config_path . ": $!"]);
    print {$fh} JSON::PP->new->canonical(1)->utf8(0)->encode($config), "\n";
    close $fh or abort(['IO_ERROR: cannot close ' . $config_path . ": $!"]);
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