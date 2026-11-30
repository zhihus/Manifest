#!/usr/bin/env perl
# hook-validate.pl — validate the `hooks:` section of .manifest/manifest.yaml
# and compute the deterministic effective state of every hook.
#
# Usage:  hook-validate.pl [path-to-manifest.yaml]
#         (default: .manifest/manifest.yaml)
#
# Output (stdout, JSON, core JSON::PP):
#   valid:   {"valid": true,  "effective": ["<g>/<h>", ...], "ineffective": ["<g>/<h>", ...]}
#   invalid: {"valid": false, "errors": ["<CODE>: <message>", ...]}
#
# Error codes: UNKNOWN_DEPENDENCY, MISSING_GROUP, DUPLICATE_ID, CYCLE,
#              PARSE_ERROR, IO_ERROR.
#
# Exit code: 0 when valid, 1 when invalid.
#
# Only the `hooks:` section is parsed (line-based, no YAML module). A file
# without a `hooks:` section is valid with an empty effective set.

use strict;
use warnings;
use JSON::PP ();

my $path = $ARGV[0] || '.manifest/manifest.yaml';

sub emit {
    my ($data) = @_;
    my $json = JSON::PP->new->canonical(1)->utf8(0);
    print $json->encode($data), "\n";
}

sub fail {
    my ($errors) = @_;
    emit({ valid => JSON::PP::false, errors => $errors });
    exit 1;
}

# ---------------------------------------------------------------------------
# Read the file
# ---------------------------------------------------------------------------
my $text;
{
    if (!-f $path) {
        fail(['IO_ERROR: file not found: ' . $path]);
    }
    open(my $fh, '<', $path) or fail(['IO_ERROR: cannot read ' . $path . ": $!" ]);
    local $/;
    $text = <$fh>;
    close $fh;
}

# ---------------------------------------------------------------------------
# Line-based parser for the `hooks:` section only.
#
# Expected shape (2-space indent):
#   hooks:                          level 0
#     groups:                       level 1
#       <group-id>:                 level 2
#         enabled: <bool>           level 3
#         hooks:                    level 3
#           <hook-id>:              level 4
#             enabled: <bool>       level 5
#             event: <string>       level 5
#             depends_on: [...]     level 5   (flow list, or block list)
#               - <dep-id>          level 6   (block list item)
# ---------------------------------------------------------------------------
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
    # Flow style: [] or [a, b/c, d]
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

    # Block list item: "- <dep>"
    if ($rest =~ /^-\s*(.*)$/) {
        if ($in_dep_block && $level == 6 && defined $cur_group && defined $cur_hook) {
            my $item = $1;
            $item =~ s/\s+#.*$//;
            $item =~ s/^\s+|\s+$//g;
            push @{$groups{$cur_group}{hooks}{$cur_hook}{depends_on}}, $item if length $item;
        }
        next;
    }

    # Key: value line
    my ($key, $val);
    if ($rest =~ /^([^:\s][^:]*?)\s*:\s*(.*)$/) {
        $key = $1;
        $val = $2;
        $val =~ s/\s+#.*$//;   # strip trailing comment
        $val =~ s/^\s+|\s+$//g;
    } else {
        # Not a recognizable key: value line at an unexpected place.
        push @parse_errors, "PARSE_ERROR: unrecognized line: $rest";
        next;
    }

    if (!$in_hooks) {
        # Looking for the top-level `hooks:` key.
        if ($level == 0 && $key eq 'hooks') {
            $in_hooks = 1;
        }
        next;
    }

    # Inside the hooks: section.
    if ($level == 0) {
        # A new top-level key ends the hooks section.
        $in_hooks = 0;
        next;
    }

    if ($level == 1) {
        # Expect `groups:`
        if ($key ne 'groups') {
            push @parse_errors, "PARSE_ERROR: expected 'groups:' under hooks:, got '$key'";
        }
        next;
    }

    if ($level == 2) {
        # New group id.
        $cur_group = $key;
        $cur_hook = undef;
        $in_dep_block = 0;
        $groups{$cur_group} = { enabled => 0, hooks => {} };
        next;
    }

    if ($level == 3) {
        # Group field: enabled / hooks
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
        # New hook id.
        if (!defined $cur_group) {
            push @parse_errors, "PARSE_ERROR: hook '$key' outside any group";
            next;
        }
        $cur_hook = $key;
        $in_dep_block = 0;
        $groups{$cur_group}{hooks}{$cur_hook} = {
            enabled => 0,
            event => undef,
            depends_on => [],
        };
        next;
    }

    if ($level == 5) {
        # Hook field.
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
            # Other hook fields (matcher, on_error, ...) are ignored for
            # validation but must not break parsing.
        }
        next;
    }

    # level >= 6 and not a list item -> unexpected.
    push @parse_errors, "PARSE_ERROR: unexpected line at indent $ind: $rest";
}

if (@parse_errors) {
    fail(\@parse_errors);
}

# ---------------------------------------------------------------------------
# Build the graph and validate.
# ---------------------------------------------------------------------------
my @all_hooks;        # ["<group>/<hook>", ...]
my %by_bare;          # bare hook id => "<group>/<hook>"
my %by_qualified;     # "<group>/<hook>" => 1
my %deps;             # "<group>/<hook>" => [ dep ids as written ]
my %group_of;         # "<group>/<hook>" => group name
my %hook_enabled;     # "<group>/<hook>" => 0|1
my %group_enabled;    # group name => 0|1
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

# Duplicate detection: a bare id appearing in two groups.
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

# Resolve dependencies and check unknown / missing-group references.
my %resolved_deps;    # "<group>/<hook>" => [ resolved qualified dep ids ]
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
            # Bare id: resolve against the whole graph.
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
    fail(\@errors);
}

# ---------------------------------------------------------------------------
# Cycle detection (DFS, report the cycle path).
# ---------------------------------------------------------------------------
my %state;            # q => 0 unvisited, 1 in-stack, 2 done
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
            # Found a back edge: extract the cycle path from the stack.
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
    push @errors, "CYCLE: dependency cycle detected: $cycle";
    fail(\@errors);
}

# ---------------------------------------------------------------------------
# Effective-state resolver (deterministic, topological via memoized DFS).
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
my @ineffective_list;
for my $q (sort @all_hooks) {
    if (is_effective($q)) {
        push @effective_list, $q;
    } else {
        push @ineffective_list, $q;
    }
}

emit({
    valid => JSON::PP::true,
    effective => \@effective_list,
    ineffective => \@ineffective_list,
});
exit 0;