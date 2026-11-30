#!/usr/bin/env perl
# hook-validate.pl — validate the `hooks:` section of .manifest/settings.yaml
# and compute the deterministic effective state of every hook.
#
# Usage:  hook-validate.pl [path-to-settings.yaml]
#         (default: .manifest/settings.yaml)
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

my $path = $ARGV[0] || '.manifest/settings.yaml';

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
my %seen_groups; # group id => 1  (duplicate-group detection)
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
# Unquoted values are returned unchanged.
sub unquote {
    my ($v) = @_;
    return $v unless defined $v;
    return $1 if $v =~ /^"(.*)"$/s;
    return $1 if $v =~ /^'(.*)'$/s;
    return $v;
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
        # New group id. A group id declared more than once is an error: the
        # later declaration would silently overwrite the earlier one.
        if (exists $seen_groups{$key}) {
            push @parse_errors, "DUPLICATE_GROUP: group '$key' is declared more than once";
        } else {
            $seen_groups{$key} = 1;
        }
        $cur_group = $key;
        $cur_hook = undef;
        $in_dep_block = 0;
        $groups{$cur_group} = { enabled => 0, enabled_raw => undef, hooks => {} };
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
            $groups{$cur_group}{enabled_raw} = $val;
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
        if (exists $groups{$cur_group}{hooks}{$key}) {
            push @parse_errors, "DUPLICATE_ID: hook id '$key' is declared more than once in group '$cur_group'";
        }
        $cur_hook = $key;
        $in_dep_block = 0;
        $groups{$cur_group}{hooks}{$cur_hook} ||= {
            enabled => 0,
            enabled_raw => undef,
            event => undef,
            matcher => undef,
            matcher_present => 0,
            on_error => undef,
            timeout_ms => undef,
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
            $hook->{enabled_raw} = $val;
        } elsif ($key eq 'event') {
            my $e = unquote($val);
            $hook->{event} = (defined $e && length $e) ? $e : undef;
        } elsif ($key eq 'matcher') {
            my $m = unquote($val);
            $hook->{matcher} = (defined $m && length $m) ? $m : undef;
            $hook->{matcher_present} = 1;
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
            push @parse_errors,
                "PARSE_ERROR: unknown hook field '$key' in hook '$cur_group/$cur_hook'";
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

# ---------------------------------------------------------------------------
# Field validation (FR 2.1): explicit booleans, supported events, valid
# non-empty matchers, supported on_error, positive-integer timeout_ms.
# Invalid values are errors; they are never coerced or silently defaulted.
# ---------------------------------------------------------------------------
my @SUPPORTED_EVENTS = (
    'SessionStart', 'UserPromptSubmit', 'PreToolUse',
    'PermissionRequest', 'PostToolUse', 'PostToolUseFailure', 'Stop',
);
my %SUPPORTED_EVENT = map { $_ => 1 } @SUPPORTED_EVENTS;

sub is_explicit_bool {
    my ($v) = @_;
    return 0 unless defined $v;
    my $l = lc $v;
    return ($l eq 'true' || $l eq 'false') ? 1 : 0;
}

# Group switches: explicit boolean required; group id must be a valid
# identifier ([A-Za-z0-9_]+).
for my $g (sort keys %groups) {
    unless ($g =~ /^[A-Za-z0-9_]+$/) {
        push @errors, "INVALID_ID: group id '$g' is not a valid identifier";
    }
    unless (is_explicit_bool($groups{$g}{enabled_raw})) {
        push @errors, "INVALID_BOOLEAN: group '$g' 'enabled' must be an explicit true/false boolean";
    }
}

# Hook fields.
for my $g (sort keys %groups) {
    for my $h (sort keys %{$groups{$g}{hooks}}) {
        my $q = "$g/$h";
        my $hook = $groups{$g}{hooks}{$h};

        # hook id must be a valid identifier ([A-Za-z0-9_]+).
        unless ($h =~ /^[A-Za-z0-9_]+$/) {
            push @errors, "INVALID_ID: hook id '$h' is not a valid identifier";
        }

        # enabled: explicit boolean required.
        unless (is_explicit_bool($hook->{enabled_raw})) {
            push @errors, "INVALID_BOOLEAN: hook '$q' 'enabled' must be an explicit true/false boolean";
        }

        # event: required and supported.
        if (!defined $hook->{event} || !length $hook->{event}) {
            push @errors, "MISSING_EVENT: hook '$q' has no event field";
        } elsif (!exists $SUPPORTED_EVENT{$hook->{event}}) {
            push @errors, "UNSUPPORTED_EVENT: hook '$q' uses unsupported event '$hook->{event}'";
        }

        # matcher: optional; when the key is present it must be a valid,
        # non-empty value. An empty matcher value is an error (it would
        # silently match everything); an absent matcher key is fine.
        if ($hook->{matcher_present}) {
            if (!defined $hook->{matcher} || !length $hook->{matcher}) {
                push @errors, "INVALID_MATCHER: hook '$q' has an empty matcher value";
            } elsif ($hook->{matcher} =~ /^[A-Za-z0-9_|]+$/) {
                my @names = grep { length } split /\|/, $hook->{matcher};
                push @errors, "INVALID_MATCHER: hook '$q' matcher '$hook->{matcher}' has no names"
                    unless @names;
            } else {
                my $ok = eval { my $re = qr{$hook->{matcher}}; 1 };
                push @errors, "INVALID_MATCHER: hook '$q' matcher '$hook->{matcher}' is not a valid regular expression"
                    unless $ok;
            }
        }

        # on_error: optional; allow or deny; deny applies only to PreToolUse.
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
my %hooks_out;    # "<group>/<hook>" => { event, matcher, on_error, timeout_ms }
for my $q (sort @all_hooks) {
    if (is_effective($q)) {
        push @effective_list, $q;
        my ($g, $h) = split m{/}, $q, 2;
        my $hook = $groups{$g}{hooks}{$h};
        $hooks_out{$q} = {
            event      => $hook->{event},
            matcher    => $hook->{matcher},
            on_error   => $hook->{on_error},
            timeout_ms => $hook->{timeout_ms},
        };
    } else {
        push @ineffective_list, $q;
    }
}

emit({
    valid => JSON::PP::true,
    effective => \@effective_list,
    ineffective => \@ineffective_list,
    hooks => \%hooks_out,
});
exit 0;