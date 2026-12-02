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
use Config ();

# Dispatcher basename (documented form). The qualified hook ID
# <group>/<hook> is appended as a single argument and serves as the second
# identity part for ownership detection. Ownership matches the command
# basename regardless of path and extension (bare, .pl, .cmd).
my $DISPATCHER = 'manifest-hook-dispatch';

# The dispatcher is deployed project-locally under <project>/.zcode/hooks/ and
# referenced through the ZCode template variable ${ZCODE_PROJECT_DIR}, which
# ZCode expands at hook-run time. This is a genuinely resolvable, non
# machine-dependent path: no bare PATH command, no hardcoded absolute path.
my $HOOKS_SUBDIR = '.zcode/hooks';
my $DISPATCHER_UNIX_CMD  = '${ZCODE_PROJECT_DIR}/' . $HOOKS_SUBDIR . '/manifest-hook-dispatch';
my $DISPATCHER_WIN_CMD   = '${ZCODE_PROJECT_DIR}/' . $HOOKS_SUBDIR . '/manifest-hook-dispatch.cmd';
# Detect Windows across all Perl build variants: native (MSWin32), Git Bash /
# MSYS2 (msys), Cygwin (cygwin), and MinGW (mingw). The OS env var is a
# fallback. The detected OS determines which entry point the generated
# configuration references, so it must match the OS where ZCode will run the
# hook (the same host that runs the synchronizer).
my $IS_WINDOWS = ($^O =~ /^(?:MSWin32|msys|cygwin|mingw)/i)
    || (($ENV{OS} || '') eq 'Windows_NT');
my $DISPATCHER_CMD = $IS_WINDOWS ? $DISPATCHER_WIN_CMD : $DISPATCHER_UNIX_CMD;

# Resolve the Perl interpreter to a form the Windows .cmd wrapper can use.
#
# ZCode runs a process hook without a shell, and the .cmd wrapper is executed by
# cmd.exe. Relying on a bare `perl` therefore requires perl to be on the PATH
# that cmd.exe (and ZCode) sees, which is not guaranteed even when Perl is
# installed (for example, Git for Windows bundles perl under
# C:\Program Files\Git\usr\bin, which is not on the global PATH by default).
#
# The .cmd is a machine-local, gitignored artifact, so it may carry the
# resolved interpreter path for THIS machine. We resolve the running
# interpreter ($^X / $Config{perlpath}) and translate the common POSIX mount
# prefixes to Windows paths. When resolution is not possible we fall back to the
# bare name `perl`, preserving the previous behaviour.
sub resolve_perl_for_cmd {
    return 'perl' unless $IS_WINDOWS;

    my @candidates;
    push @candidates, $^X if defined $^X && length $^X;
    my $pp = $Config::Config{perlpath};
    push @candidates, $pp if defined $pp && length $pp;

    for my $cand (@candidates) {
        next unless defined $cand && length $cand;
        my $win = posix_to_windows_path($cand);
        next unless defined $win;
        return $win;
    }
    return 'perl';
}

# Translate a POSIX-style interpreter path (as seen under msys/cygwin) to a
# Windows path. Absolute /c/..., /cygdrive/c/..., and /usr/... forms are
# handled; anything already Windows-shaped (a drive letter or backslashes) is
# returned as-is. Returns undef when the path cannot be translated confidently,
# so the caller can fall back to a bare `perl`.
sub posix_to_windows_path {
    my ($p) = @_;
    return undef unless defined $p && length $p;
    # Already Windows-shaped.
    return $p if $p =~ /^[A-Za-z]:[\\\/]/ || $p =~ /\\/;
    # Prefer cygpath when available (it knows the exact mount table).
    if ($p =~ m{^/}) {
        my $out = `cygpath -w "$p" 2>/dev/null`;
        if (defined $out && $out =~ /\S/) {
            chomp $out;
            $out =~ s/\r\z//;
            return $out if $out =~ /^[A-Za-z]:/;
        }
    }
    # /usr/... under Git for Windows lives in <GitRoot>/usr/... ; resolve the
    # Git root from the running perl's own location is unreliable, so handle the
    # explicit drive-mount forms only.
    if ($p =~ m{^/(?:cygdrive/)?([A-Za-z])/(.*)\z}) {
        my ($drive, $rest) = (uc $1, $2);
        $rest =~ s{/}{\\}g;
        return "$drive:\\$rest";
    }
    return undef;
}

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
        command => $DISPATCHER_CMD,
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
    # dispatcher, with or without a .pl or .cmd extension (project-local
    # entry points on either OS). The ${ZCODE_PROJECT_DIR} prefix is stripped
    # by the path removal below.
    my $base = $cmd;
    # Windows command paths may use backslashes even when the synchronizer
    # itself runs under a POSIX-compatible Perl. Normalize separators before
    # extracting the basename so ownership is OS-independent.
    $base =~ s{\\}{/}g;
    $base =~ s{.*/}{};
    # Strip a .pl or .cmd entry-point extension so the project-local entry
    # points (manifest-hook-dispatch, .pl, .cmd) all reduce to the dispatcher
    # basename. The dot is a literal dot (\., not \\., which would require a
    # real backslash in the command).
    $base =~ s{\.(?:pl|cmd)\z}{};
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
# Deploy the dispatcher, handler root, and catalog into the project-local
# .zcode/hooks/ directory, and create the cross-platform entry points. This
# runs only when at least one effective hook exists, and is idempotent.
# ---------------------------------------------------------------------------
if (@effective_list) {
    deploy_dispatcher($config_path);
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

# ---------------------------------------------------------------------------
# Deployment helpers. The dispatcher, handler root, and catalog are copied into
# the project-local .zcode/hooks/ directory so each project is self-contained
# for hooks. All writes are idempotent (content-compared before writing).
# ---------------------------------------------------------------------------

sub deploy_dispatcher {
    my ($config_path) = @_;
    my $zcode_dir = $config_path;
    $zcode_dir =~ s{/[^/]+$}{};
    $zcode_dir =~ s{\\[^\\]+$}{};
    $zcode_dir = '.' unless length $zcode_dir;
    my $hooks_dir = "$zcode_dir/hooks";
    unless (-d $zcode_dir) {
        mkdir($zcode_dir) or abort(['IO_ERROR: cannot create ' . $zcode_dir . ": $!"]);
    }
    unless (-d $hooks_dir) {
        mkdir($hooks_dir) or abort(['IO_ERROR: cannot create ' . $hooks_dir . ": $!"]);
    }

    # Deploy the Perl dispatcher. It is self-locating, so from the project-local
    # location it finds hook-dispatch/ and hook-catalog.json as siblings. Three
    # entry points are produced so the dispatcher launches on both operating
    # systems via ZCode's type:"process" runner without a shell:
    #   manifest-hook-dispatch.pl   canonical Perl dispatcher (referenced by .cmd)
    #   manifest-hook-dispatch      Unix entry point (shebang + executable bit)
    #   manifest-hook-dispatch.cmd  Windows entry point (batch wrapper -> .pl)
    my $dispatcher_src = "$SCRIPT_DIR/manifest-hook-dispatch.pl";
    abort(['DEPLOY_MISSING: dispatcher not found: ' . $dispatcher_src])
        unless -f $dispatcher_src;
    my $dispatcher_body = read_file($dispatcher_src);
    abort(['DEPLOY_FAILED: cannot read ' . $dispatcher_src])
        unless defined $dispatcher_body;

    # Normalize the Perl dispatcher to LF line endings. On a Windows checkout
    # the source may carry CRLF; copied verbatim that would make the shebang
    # `#!/usr/bin/env perl\r`, which fails on Linux with a confusing
    # "perl\r: No such file or directory". LF is correct for Perl on both
    # operating systems, so the .pl and the Unix entry point are always LF.
    $dispatcher_body =~ s/\r\n/\n/g;

    # Canonical .pl file, referenced by the Windows .cmd wrapper.
    my $pl_entry = "$hooks_dir/manifest-hook-dispatch.pl";
    write_if_changed($pl_entry, $dispatcher_body)
        or abort(['DEPLOY_FAILED: cannot write ' . $pl_entry]);

    # Unix entry point: an extension-less copy carrying the shebang and the
    # executable bit, launched directly by ZCode's process runner.
    my $unix_entry = "$hooks_dir/manifest-hook-dispatch";
    write_if_changed($unix_entry, $dispatcher_body)
        or abort(['DEPLOY_FAILED: cannot write ' . $unix_entry]);
    chmod(0755, $unix_entry)
        or abort(['DEPLOY_FAILED: cannot set executable bit on ' . $unix_entry . ": $!"]);

    # Windows entry point: a batch wrapper that invokes the Perl dispatcher.
    # CRLF line endings are required for a batch file.
    #
    # The wrapper resolves Perl itself when possible (an absolute interpreter
    # path recorded for this machine) and otherwise falls back to `perl` on
    # PATH. This avoids depending on a bare `perl` being globally resolvable,
    # which is not guaranteed even when Perl is installed (see
    # resolve_perl_for_cmd). The .cmd is a gitignored, machine-local artifact,
    # so recording this machine's interpreter path here is acceptable.
    my $cmd_entry = "$hooks_dir/manifest-hook-dispatch.cmd";
    my $perl_exe  = resolve_perl_for_cmd();
    my $cmd_body  = "\@echo off\r\n"
                  . "\"$perl_exe\" \"%~dp0manifest-hook-dispatch.pl\" %*\r\n";
    write_if_changed($cmd_entry, $cmd_body)
        or abort(['DEPLOY_FAILED: cannot write ' . $cmd_entry]);

    # Deploy the catalog (normalized to LF like the dispatcher).
    my $catalog_src = "$SCRIPT_DIR/hook-catalog.json";
    my $catalog_dst = "$hooks_dir/hook-catalog.json";
    abort(['DEPLOY_MISSING: catalog not found: ' . $catalog_src])
        unless -f $catalog_src;
    my $catalog_body = read_file($catalog_src);
    abort(['DEPLOY_FAILED: cannot read ' . $catalog_src])
        unless defined $catalog_body;
    $catalog_body =~ s/\r\n/\n/g;
    my $catalog_data = eval { JSON::PP->new->utf8(0)->decode($catalog_body) };
    abort(['DEPLOY_FAILED: hook catalog is not a valid JSON object'])
        unless defined $catalog_data && ref($catalog_data) eq 'HASH';
    write_if_changed($catalog_dst, $catalog_body)
        or abort(['DEPLOY_FAILED: cannot write ' . $catalog_dst]);

    # Deploy ONLY handlers referenced by the production catalog. The source
    # directory also contains test fixtures; recursively copying it would leak
    # fixture_handler.pl and sleep_handler.pl into every consumer project.
    my @approved_handlers;
    my %seen_handler;
    for my $id (sort keys %$catalog_data) {
        my $entry = $catalog_data->{$id};
        abort(['DEPLOY_FAILED: invalid catalog entry for ' . $id])
            unless ref($entry) eq 'HASH'
                && defined $entry->{handler}
                && !ref($entry->{handler})
                && length $entry->{handler}
                && $entry->{handler} !~ m{[/\\]};
        my $name = $entry->{handler};
        abort(['DEPLOY_MISSING: catalog handler not found: ' . $name])
            unless -f "$SCRIPT_DIR/hook-dispatch/$name";
        push @approved_handlers, $name unless $seen_handler{$name}++;
    }
    my $handler_src = "$SCRIPT_DIR/hook-dispatch";
    my $handler_dst = "$hooks_dir/hook-dispatch";
    deploy_approved_handlers($handler_src, $handler_dst, \@approved_handlers)
        or abort(['DEPLOY_FAILED: cannot deploy approved handlers to ' . $handler_dst]);

    # Deploy shared runtime support files: modules required by handlers that are
    # not themselves catalog entries. Handlers load them with a relative
    # require() from their own directory, so they must sit beside the handlers.
    # The list is fixed and small; a missing source is not fatal here (older
    # deployments simply lack the module), but a present-but-unwritable
    # destination aborts.
    my @support_files = qw(task_write_gate_lib.pl);
    for my $sup (@support_files) {
        my $src = "$handler_src/$sup";
        next unless -f $src;
        my $dst = "$handler_dst/$sup";
        my $content = read_file($src);
        abort(['DEPLOY_FAILED: cannot read ' . $src]) unless defined $content;
        $content =~ s/\r\n/\n/g;
        if (-f $dst) {
            my $existing = read_file($dst);
            next if defined $existing && $existing eq $content;
            unlink $dst or abort(['DEPLOY_FAILED: cannot replace ' . $dst]);
        }
        open(my $fh, '>:raw', $dst) or abort(['DEPLOY_FAILED: cannot write ' . $dst]);
        print {$fh} $content or abort(['DEPLOY_FAILED: cannot write ' . $dst]);
        close $fh or abort(['DEPLOY_FAILED: cannot write ' . $dst]);
    }
}

sub read_file {
    my ($path) = @_;
    open(my $fh, '<:raw', $path) or return undef;
    local $/;
    my $data = <$fh>;
    close $fh;
    return $data;
}

# write_if_changed PATH CONTENT — idempotent write. Returns 1 on success
# (whether the file was written or already had identical content) and 0 only on
# a real error (undefined content, or an I/O failure). Callers treat a falsey
# return as a deployment failure, so the no-op case MUST return true.
sub write_if_changed {
    my ($path, $content) = @_;
    return 0 unless defined $content;
    if (-f $path) {
        my $existing = read_file($path);
        return 1 if defined $existing && $existing eq $content;
        # The destination exists with different content: remove it first. On
        # Windows an existing read-only file cannot be opened with '>' (the
        # dispatcher entry point is chmod 0755), so truncate-in-place is not
        # portable. Unlinking first makes the overwrite reliable on both
        # operating systems; the subsequent write recreates the file.
        unlink $path;
    }
    open(my $fh, '>:raw', $path) or return 0;
    print {$fh} $content or do { close $fh; return 0; };
    close $fh or return 0;
    return 1;
}

sub deploy_approved_handlers {
    my ($src, $dst, $names) = @_;
    unless (-d $dst) {
        mkdir($dst) or return 0;
    }

    for my $name (@$names) {
        return 0 unless defined $name && length $name && $name !~ m{[/\\]};
        my $source = "$src/$name";
        my $target = "$dst/$name";
        return 0 unless -f $source;
        my $content = read_file($source);
        return 0 unless defined $content;
        $content =~ s/\r\n/\n/g;
        if (-f $target) {
            my $existing = read_file($target);
            next if defined $existing && $existing eq $content;
            unlink $target or return 0;
        }
        open(my $fh, '>:raw', $target) or return 0;
        print {$fh} $content or do { close $fh; return 0; };
        close $fh or return 0;
    }

    # Remove only unchanged copies of the two test fixtures leaked by older
    # synchronizer versions. Preserve modified fixtures and all other files.
    for my $fixture (qw(fixture_handler.pl sleep_handler.pl)) {
        my $source = "$src/$fixture";
        my $target = "$dst/$fixture";
        next unless -f $source && -f $target;
        my $source_content = read_file($source);
        my $target_content = read_file($target);
        next unless defined $source_content && defined $target_content;
        $source_content =~ s/\r\n/\n/g;
        $target_content =~ s/\r\n/\n/g;
        unlink $target if $target_content eq $source_content;
    }
    return 1;
}