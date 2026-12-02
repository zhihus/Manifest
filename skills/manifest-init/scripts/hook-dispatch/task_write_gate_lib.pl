#!/usr/bin/perl
# task_write_gate_lib.pl — shared library for the Manifest Task Write Gate.
#
# This library is used by two components:
#   * task_write_gate.pl   — the blocking PreToolUse handler (verifier);
#   * capability.pl        — the Orchestrator-side capability issuer (CLI).
#
# It is a COOPERATIVE model, not an isolation boundary. A capability carries an
# HMAC integrity value produced with a local key. The MAC makes the capability
# tamper-evident within the cooperative workflow; it does NOT isolate the key or
# the issuance operation from processes running with the same OS rights. This is
# a documented limitation of this version (see design.md, "Explicit
# limitation").
#
# Core modules only (JSON::PP, Digest::SHA, File::Spec, POSIX). No shell. No new
# runtime package is introduced.
#
# Layout under the project root:
#   <project>/.zcode/task-write-gate/key                HMAC key (hex), mode 600
#   <project>/.zcode/task-write-gate/caps/<session>     capability document (JSON)
#   <project>/.zcode/task-write-gate/lock-state/<session> lock-state sidecar (JSON)
#
# The capability document (all fields required):
#   { "v":2, "project":<canonical>, "session":<id>, "task":<id>,
#     "lock_owner":<id>, "fencing_generation":<int>,
#     "issued_at":<epoch>, "expires_at":<epoch>,
#     "lock_expires_at":<epoch>, "lock_confirmed_at":<epoch>,
#     "lock_confirmation":"acquired"|"heartbeat", "mac":<hex> }
#
# The lock-state sidecar mirrors the lock metadata the Orchestrator confirmed:
#   { "v":1, "project":<canonical>, "session":<id>, "task":<id>,
#     "lock_owner":<id>, "fencing_generation":<int>,
#     "lock_expires_at":<epoch>, "lock_confirmed_at":<epoch>,
#     "lock_confirmation":"acquired"|"heartbeat", "updated_at":<epoch>, "mac":<hex> }
# It exists so that the handler can confirm the current lock state independently
# of the capability and fail closed when it cannot. It is never given a lock token.
#
# The MAC is computed over the canonical JSON encoding of every field EXCEPT
# "mac", using the project key. Any missing/extra field or a wrong length makes
# validation fail closed.

package Manifest::TaskWriteGate;

use strict;
use warnings;
use JSON::PP ();
use Digest::SHA ();
use File::Spec ();

our $VERSION = '1.0.0';

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
my $STATE_DIRNAME = '.zcode/task-write-gate';
my $CAPS_SUBDIR  = 'caps';
my $LOCK_SUBDIR  = 'lock-state';
my $KEY_FILENAME = 'key';
my $PROTOCOL_VERSION = 2;
my $LOCK_STATE_VERSION = 1;

# Tool classification. Names are matched case-sensitively against the ZCode
# tool name. Aliases are handled by classify_tool().
my %WRITE_TOOLS = map { $_ => 1 } qw(Write Edit ApplyPatch NotebookEdit);
my %EXEC_TOOLS  = map { $_ => 1 } qw(Bash Shell Terminal);
my %DISPATCH_TOOLS = map { $_ => 1 } qw(Agent Task);

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

sub _is_windows {
    return ($^O =~ /^(?:MSWin32|msys|cygwin|mingw)/i) ? 1 : 0;
}

sub json_true  { return JSON::PP::true; }
sub json_false { return JSON::PP::false; }

# canonical_json(REF) -> string
# Deterministic (sorted-key) JSON encoding. Used for MAC computation so that the
# issuer and the verifier agree byte-for-byte.
sub canonical_json {
    my ($ref) = @_;
    return JSON::PP->new->canonical(1)->utf8(0)->allow_nonref(0)->encode($ref);
}

# canonical_path(PATH) -> string
# Absolute, separator-normalized path. On Windows the result is lower-cased so
# that drive-letter and case variants compare equal. Never dies; returns the
# best-effort input when resolution is not possible.
sub canonical_path {
    my ($p) = @_;
    return '' unless defined $p && length $p;
    my $abs = eval { File::Spec->rel2abs($p) };
    $abs = $p unless defined $abs && length $abs;
    $abs =~ s{\\}{/}g;
    $abs =~ s{/+}{/}g;
    $abs =~ s{/\z}{} unless $abs eq '/';
    $abs = lc $abs if _is_windows();
    return $abs;
}

# _normalize_lexical(ABS_PATH) -> normalized path (string-level collapse of
# '.', '..' and duplicate separators). Must not follow symlinks: callers that
# need the real path must use -l checks afterwards.
sub _normalize_lexical {
    my ($abs) = @_;
    return '' unless defined $abs && length $abs;
    $abs =~ s{\\}{/}g;
    my $prefix = '';
    if ($abs =~ m{\A([A-Za-z]:)/}) {
        $prefix = lc($1) . '/';
        $abs    = substr($abs, 3);
    } elsif ($abs =~ m{\A/}) {
        $prefix = '/';
        $abs    = substr($abs, 1);
    } else {
        # Relative input (should not reach here; keep as-is).
        $prefix = '';
    }
    my @out;
    for my $part (split m{/}, $abs) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') {
            pop @out;
            next;
        }
        push @out, $part;
    }
    my $result = $prefix . (@out ? join('/', @out) : '');
    $result =~ s{/\z}{} unless $result eq '/' || $result =~ m{\A[A-Za-z]:/\z};
    $result = lc $result if _is_windows();
    return $result;
}

# resolve_target_path(PROJECT_CANON, TARGET) -> normalized absolute path or ''
# Handles both absolute targets and relative ones (resolved against the project
# root, never the process CWD). Separator-agnostic.
sub resolve_target_path {
    my ($project_canon, $target) = @_;
    return '' unless defined $project_canon && length $project_canon;
    return '' unless defined $target && length $target;
    my $raw = $target;
    $raw =~ s{\\}{/}g;
    my $abs;
    if ($raw =~ m{\A[A-Za-z]:/}) {
        $abs = $raw;                          # absolute, Windows drive letter
    } elsif ($raw =~ m{\A/}) {
        $abs = $raw;                          # absolute, POSIX style
    } elsif ($raw =~ m{\A[A-Za-z]:}) {
        # Drive-relative like "C:foo" — treat as absolute under the drive root
        # of the current directory's drive is unsafe; treat as relative.
        $abs = "$project_canon/$raw";
    } else {
        $abs = "$project_canon/$raw";         # relative to the project root
    }
    return _normalize_lexical($abs);
}

# target_within_project(PROJECT_CANON, ABS_NORMALIZED) -> 1|0
sub target_within_project {
    my ($project_canon, $abs) = @_;
    return 0 unless defined $project_canon && length $project_canon;
    return 0 unless defined $abs && length $abs;
    return 1 if $abs eq $project_canon;
    return 1 if index($abs, "$project_canon/") == 0;
    return 0;
}

# target_components_safe(PROJECT_CANON, ABS_NORMALIZED) -> (ok, reason)
# Walks every component of the resolved target path from the project root and
# rejects anything that is a symbolic link (or, on Windows, a reparse point
# visible through the POSIX stat layer). Confirmed detection in the current
# Windows/MSYS environment: regular symlinks (file and directory) and junctions
# (mklink /J). Other reparse point types are not verified and not supported.
# The missing leaf is allowed only if every ancestor is safe; the leaf itself
# is checked whenever it exists.
sub target_components_safe {
    my ($project_canon, $abs) = @_;
    return (0, 'outside_project') unless target_within_project($project_canon, $abs);
    my $rel = substr($abs, length($project_canon));
    $rel =~ s{\A/}{};
    my $cur = $project_canon;
    for my $part (split m{/}, $rel) {
        next if $part eq '';
        $cur = "$cur/$part";
        if (-l $cur) {
            return (0, 'symlink');
        }
    }
    return (1, 'ok');
}

# random_key_hex() -> 64 hex chars
# Best-effort cryptographic randomness for the local HMAC key. Prefers the OS
# entropy device; falls back to a SHA-256 mix of several entropy sources. The
# fallback is weaker but acceptable for a cooperative tamper-evidence key (this
# version is explicitly not an OS security boundary).
sub random_key_hex {
    for my $dev ('/dev/urandom', '/dev/random') {
        if (open(my $fh, '<:raw', $dev)) {
            my $buf = '';
            my $n = read($fh, $buf, 32);
            close $fh;
            return unpack('H*', $buf) if defined $n && $n == 32;
        }
    }
    my $seed = join('|',
        time(), $$, rand(),
        scalar(localtime), $^O,
        defined $ENV{PATH} ? $ENV{PATH} : '',
        defined $ENV{ZCODE_SESSION_ID} ? $ENV{ZCODE_SESSION_ID} : '',
    );
    my $acc = Digest::SHA::sha256_hex($seed);
    for (1 .. 24) {
        $acc = Digest::SHA::sha256_hex($acc . rand() . time() . $$);
    }
    return substr($acc, 0, 64);
}

# hmac_sha256_hex(DATA, KEY_HEX) -> hex
# Manual HMAC-SHA256 (no Digest::HMAC dependency). RFC 2104.
sub hmac_sha256_hex {
    my ($data, $key_hex) = @_;
    $data    = '' unless defined $data;
    $key_hex = '' unless defined $key_hex;
    my $key = pack('H*', $key_hex);
    my $block = 64;
    if (length($key) > $block) {
        $key = Digest::SHA::sha256($key);
    }
    $key .= "\x00" x ($block - length($key));
    my $ipad = $key ^ ("\x36" x $block);
    my $opad = $key ^ ("\x5c" x $block);
    my $inner = Digest::SHA::sha256($ipad . $data);
    return Digest::SHA::sha256_hex($opad . $inner);
}

# compute_mac(CLAIMS_HASH, KEY_HEX) -> hex
# MAC over the canonical JSON of the claims with the "mac" field removed.
sub compute_mac {
    my ($claims, $key_hex) = @_;
    my %copy = %$claims;
    delete $copy{mac};
    return hmac_sha256_hex(canonical_json(\%copy), $key_hex);
}

# ---------------------------------------------------------------------------
# Project / event resolution
# ---------------------------------------------------------------------------

# resolve_project_root(EVENT) -> canonical project path (or '' when unknown)
# Order:
#   1. MANIFEST_TASK_WRITE_GATE_PROJECT (explicit override, tests/embedded);
#   2. derive from this file's own location when deployed under
#      <project>/.zcode/hooks/hook-dispatch/;
#   3. ZCODE_PROJECT_DIR (set by ZCode for the hook process);
#   4. the event "cwd" field.
sub resolve_project_root {
    my ($event) = @_;

    if (defined $ENV{MANIFEST_TASK_WRITE_GATE_PROJECT}
        && length $ENV{MANIFEST_TASK_WRITE_GATE_PROJECT}) {
        return canonical_path($ENV{MANIFEST_TASK_WRITE_GATE_PROJECT});
    }

    my $file = __FILE__;
    $file =~ s{\\}{/}g;
    if ($file =~ m{\A(.*)/\.zcode/hooks/hook-dispatch/[^/]+\z}) {
        return canonical_path($1);
    }

    if (defined $ENV{ZCODE_PROJECT_DIR} && length $ENV{ZCODE_PROJECT_DIR}) {
        return canonical_path($ENV{ZCODE_PROJECT_DIR});
    }

    if (ref($event) eq 'HASH' && defined $event->{cwd} && length $event->{cwd}) {
        return canonical_path($event->{cwd});
    }

    return '';
}

# verify_project_root(PROJECT_CANON) -> (ok, reason)
# Walks every existing component of the project root from the filesystem root
# down, rejecting any component that is a symbolic link or reparse point.
# Confirmed detection in the current Windows/MSYS environment: regular symlinks
# (file and directory) and junctions (mklink /J); other reparse point types are
# not verified and not supported. A component that is missing, unreadable or
# not a directory cannot be verified and is a denial. Callers must not trust
# the project root until this returns ok.
sub verify_project_root {
    my ($project_canon) = @_;
    return (0, 'missing') unless defined $project_canon && length $project_canon;

    my $abs = $project_canon;
    $abs =~ s{\\}{/}g;
    my ($prefix, $rest);
    if ($abs =~ m{\A([A-Za-z]:)/(.*)\z}) {
        $prefix = lc($1) . '/';
        $rest   = $2;
    } elsif ($abs =~ m{\A/(.*)\z}) {
        $prefix = '/';
        $rest   = $1;
    } else {
        return (0, 'not_absolute');
    }

    # The filesystem root itself must be verifiable.
    return (0, 'not_verifiable') unless -e $prefix && -d $prefix;
    return (0, 'symlink') if -l $prefix;

    my @parts = grep { length } split m{/}, $rest;
    my $cur = $prefix;
    for my $part (@parts) {
        # $prefix ('/' or 'C:/') already ends with a separator.
        $cur = ($cur =~ m{/$}) ? "$cur$part" : "$cur/$part";
        return (0, 'not_found') unless -e $cur;
        return (0, 'not_directory') unless -d $cur;
        return (0, 'symlink') if -l $cur;
    }

    return (1, 'ok');
}

sub extract_tool_name {
    my ($event) = @_;
    return '' unless ref($event) eq 'HASH';
    for my $k (qw(toolName tool_name name)) {
        my $v = $event->{$k};
        return $v if defined $v && !ref($v) && length $v;
    }
    return '';
}

sub extract_session_id {
    my ($event) = @_;
    return '' unless ref($event) eq 'HASH';
    for my $k (qw(sessionId session_id)) {
        my $v = $event->{$k};
        return $v if defined $v && !ref($v) && length $v;
    }
    return '';
}

sub extract_tool_input {
    my ($event) = @_;
    return {} unless ref($event) eq 'HASH';
    for my $k (qw(toolInput tool_input input)) {
        my $v = $event->{$k};
        return $v if ref($v) eq 'HASH';
    }
    return {};
}

# extract_target_paths(EVENT) -> [ path, ... ]
# File paths that a Write/Edit operation would modify. Unknown shapes yield an
# empty list, which the caller treats as "cannot verify" (fail closed).
sub extract_target_paths {
    my ($event) = @_;
    my $in = extract_tool_input($event);
    my @paths;
    for my $k (qw(file_path filePath path filename file target_path)) {
        my $v = $in->{$k};
        push @paths, $v if defined $v && !ref($v) && length $v;
    }
    # An Edit with multiple edits may carry an "edits" array.
    if (ref($in->{edits}) eq 'ARRAY') {
        for my $e (@{$in->{edits}}) {
            next unless ref($e) eq 'HASH';
            push @paths, $e->{file_path} if defined $e->{file_path} && !ref($e->{file_path});
        }
    }
    return @paths;
}

# ---------------------------------------------------------------------------
# Tool classification
# ---------------------------------------------------------------------------
# Returns one of: 'write', 'exec', 'dispatch', 'mcp', 'readonly', 'unknown'.
# 'unknown' is treated as unconfirmed by the caller (fail closed while active).
sub classify_tool {
    my ($name) = @_;
    return 'unknown' unless defined $name && length $name;
    return 'write'    if $WRITE_TOOLS{$name};
    return 'exec'     if $EXEC_TOOLS{$name};
    return 'dispatch' if $DISPATCH_TOOLS{$name};
    return 'mcp'      if $name =~ /^mcp__/;
    # Read-only / non-mutation tools are explicitly enumerated so that an
    # unknown name is never silently treated as read-only.
    my %readonly = map { $_ => 1 } qw(
        Read Glob Grep WebFetch WebSearch TodoWrite TodoRead WaitForMcpServers
        ExitPlanMode ListFiles ListDirectory NotebookRead NotebookFiles
        GetErrors GetDiagnostics Fetch
    );
    return 'readonly' if $readonly{$name};
    return 'unknown';
}

# ---------------------------------------------------------------------------
# Protected control state
# ---------------------------------------------------------------------------
# A write to these targets is denied even with a valid capability: the gate must
# never let an authorized session modify security/control state, and must
# compose with (never weaken) manifest_config_write_guard.pl.
my @PROTECTED_BASENAMES = (
    'manifest.yaml', 'manifest.yaml.checksum',
    'settings.yaml', 'settings.yaml.sha256',
);
my @PROTECTED_SUBPATHS = (
    '.zcode/config.json',
    '.zcode/hooks',
    '.zcode/task-write-gate',
);

# is_protected_target(PROJECT_CANON, TARGET) -> bool
# TARGET may be absolute or relative to the project root.
sub is_protected_target {
    my ($project_canon, $target) = @_;
    return 0 unless defined $target && length $target;

    my $raw = $target;
    $raw =~ s{\\}{/}g;

    # Basename protection (matches manifest_config_write_guard semantics).
    my $base = $raw;
    $base =~ s{.*/}{};
    for my $p (@PROTECTED_BASENAMES) {
        return 1 if $base eq $p;
    }

    # Path-based protection: resolve the target and test containment.
    my $canon = resolve_target_path($project_canon, $target);
    return 0 unless length $canon;
    my $proj = $project_canon;
    for my $sub (@PROTECTED_SUBPATHS) {
        my $full = _normalize_lexical("$proj/$sub");
        return 1 if $canon eq $full;
        return 1 if index($canon, "$full/") == 0;
    }
    return 0;
}

# ---------------------------------------------------------------------------
# Capability store
# ---------------------------------------------------------------------------

sub state_dir  { my ($project) = @_; return "$project/$STATE_DIRNAME"; }
sub caps_dir   { my ($project) = @_; return state_dir($project) . "/$CAPS_SUBDIR"; }
sub lock_state_dir { my ($project) = @_; return state_dir($project) . "/$LOCK_SUBDIR"; }
sub key_path   { my ($project) = @_; return state_dir($project) . "/$KEY_FILENAME"; }

# _safe_rel_components(PROJECT, RELATIVE) -> 1|0
# Walks the relative path from the project root and rejects a symlink as ANY
# path component (intermediate directory or leaf). The capability/lock-state
# files must live inside the real project tree, not through a link.
sub _safe_rel_components {
    my ($project, $rel) = @_;
    return 0 unless defined $rel && length $rel;
    my $cur = $project;
    for my $part (split m{/}, $rel) {
        next if $part eq '';
        $cur = "$cur/$part";
        return 0 if -l $cur;
    }
    return 1;
}

sub capability_path {
    my ($project, $session) = @_;
    return undef unless defined $session && length $session;
    # The session id is used as a file name. Reject separators / traversal so a
    # crafted session value can never escape the capability directory.
    return undef if $session =~ m{[/\\]} || $session =~ /\.\./;
    return caps_dir($project) . "/$session.json";
}

sub lock_state_path {
    my ($project, $session) = @_;
    return undef unless defined $session && length $session;
    # Same traversal guard as capability_path; the session id is a file name.
    return undef if $session =~ m{[/\\]} || $session =~ /\.\./;
    return lock_state_dir($project) . "/$session.json";
}

# load_key(PROJECT) -> hex string or undef
sub load_key {
    my ($project) = @_;
    return undef unless _safe_rel_components($project, $STATE_DIRNAME);
    my $p = key_path($project);
    return undef unless -f $p;
    return undef if -l $p;   # reject symlinked key (defense in depth)
    open(my $fh, '<:raw', $p) or return undef;
    local $/;
    my $t = <$fh>;
    close $fh;
    return undef unless defined $t;
    $t =~ s/\s+\z//;
    return undef unless $t =~ /^[0-9a-fA-F]{64}$/;
    return lc $t;
}

# write_key(PROJECT, KEY_HEX) -> 1|0
# Creates the state directory, then writes the key with restrictive
# permissions before content. Returns success.
sub write_key {
    my ($project, $key_hex) = @_;
    return 0 unless _safe_rel_components($project, $STATE_DIRNAME);
    my $dir = state_dir($project);
    return 0 unless ensure_dir($dir);
    my $p = key_path($project);
    return 0 if -l $p;
    my $tmp = "$dir/.key.$$";
    open(my $fh, '>', $tmp) or return 0;
    if (_is_windows()) {
        chmod(0600, $tmp);
    } else {
        chmod(0600, $tmp);
    }
    print {$fh} "$key_hex\n" or do { close $fh; unlink $tmp; return 0; };
    close $fh or do { unlink $tmp; return 0; };
    if (-f $p) { unlink $p; }
    return rename($tmp, $p) ? 1 : do { unlink $tmp; 0 };
}

# ensure_dir(DIR) -> 1|0  (recursive, best effort)
sub ensure_dir {
    my ($dir) = @_;
    return 1 if -d $dir;
    my @parts = split m{/}, $dir;
    my $cur = '';
    for my $part (@parts) {
        next if $part eq '';
        $cur = ($cur eq '' && $dir =~ m{^/}) ? "/$part" : ($cur eq '' ? $part : "$cur/$part");
        next if -d $cur;
        mkdir($cur) or return 0 unless -d $cur;
    }
    return -d $dir ? 1 : 0;
}

# load_capability(PROJECT, SESSION) -> hashref|undef
sub load_capability {
    my ($project, $session) = @_;
    my $p = capability_path($project, $session);
    return undef unless defined $p;
    return undef unless _safe_rel_components($project, "$STATE_DIRNAME/$CAPS_SUBDIR");
    return undef unless -f $p && !-l $p;
    open(my $fh, '<:raw', $p) or return undef;
    local $/;
    my $t = <$fh>;
    close $fh;
    return undef unless defined $t;
    my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
    return undef unless ref($d) eq 'HASH';
    return $d;
}

# write_capability(PROJECT, CLAIMS) -> 1|0
# Atomic: temp file in the same directory, restrictive permissions, then rename.
sub write_capability {
    my ($project, $claims) = @_;
    return 0 unless _safe_rel_components($project, "$STATE_DIRNAME/$CAPS_SUBDIR");
    my $dir = caps_dir($project);
    return 0 unless ensure_dir($dir);
    my $session = $claims->{session};
    my $dest = capability_path($project, $session);
    return 0 unless defined $dest;
    return 0 if -l $dest;
    my $tmp = "$dir/.cap.$$";
    open(my $fh, '>', $tmp) or return 0;
    chmod(0600, $tmp);
    print {$fh} canonical_json($claims), "\n" or do { close $fh; unlink $tmp; return 0; };
    close $fh or do { unlink $tmp; return 0; };
    # Re-read and re-parse the serialized document before publishing it.
    open(my $vf, '<:raw', $tmp) or do { unlink $tmp; return 0; };
    local $/;
    my $recheck = <$vf>;
    close $vf;
    my $redecoded = eval { JSON::PP->new->utf8(0)->decode($recheck) };
    unless (ref($redecoded) eq 'HASH') { unlink $tmp; return 0; }
    if (-f $dest) { unlink $dest; }
    return rename($tmp, $dest) ? 1 : do { unlink $tmp; 0 };
}

sub revoke_capability {
    my ($project, $session) = @_;
    my $p = capability_path($project, $session);
    return 0 unless defined $p;
    return 0 unless _safe_rel_components($project, "$STATE_DIRNAME/$CAPS_SUBDIR");
    return 1 unless -e $p;
    return 0 if -l $p;   # never unlink a symlinked file
    return unlink($p) ? 1 : 0;
}

# load_lock_state(PROJECT, SESSION) -> hashref|undef
sub load_lock_state {
    my ($project, $session) = @_;
    my $p = lock_state_path($project, $session);
    return undef unless defined $p;
    return undef unless _safe_rel_components($project, "$STATE_DIRNAME/$LOCK_SUBDIR");
    return undef unless -f $p && !-l $p;
    open(my $fh, '<:raw', $p) or return undef;
    local $/;
    my $t = <$fh>;
    close $fh;
    return undef unless defined $t;
    my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
    return undef unless ref($d) eq 'HASH';
    return $d;
}

# write_lock_state(PROJECT, STATE) -> 1|0
# Atomic: temp file in the same directory, restrictive permissions, re-read,
# then rename. The lock-state sidecar is never given a token.
sub write_lock_state {
    my ($project, $state) = @_;
    return 0 unless _safe_rel_components($project, "$STATE_DIRNAME/$LOCK_SUBDIR");
    my $dir = lock_state_dir($project);
    return 0 unless ensure_dir($dir);
    my $session = $state->{session};
    my $dest = lock_state_path($project, $session);
    return 0 unless defined $dest;
    return 0 if -l $dest;
    my $tmp = "$dir/.lock-state.$$";
    open(my $fh, '>', $tmp) or return 0;
    chmod(0600, $tmp);
    print {$fh} canonical_json($state), "\n" or do { close $fh; unlink $tmp; return 0; };
    close $fh or do { unlink $tmp; return 0; };
    # Re-read and re-parse the serialized document before publishing it.
    open(my $vf, '<:raw', $tmp) or do { unlink $tmp; return 0; };
    local $/;
    my $recheck = <$vf>;
    close $vf;
    my $redecoded = eval { JSON::PP->new->utf8(0)->decode($recheck) };
    unless (ref($redecoded) eq 'HASH') { unlink $tmp; return 0; }
    if (-f $dest) { unlink $dest; }
    return rename($tmp, $dest) ? 1 : do { unlink $tmp; 0 };
}

# revoke_lock_state(PROJECT, SESSION) -> 1|0
sub revoke_lock_state {
    my ($project, $session) = @_;
    my $p = lock_state_path($project, $session);
    return 0 unless defined $p;
    return 0 unless _safe_rel_components($project, "$STATE_DIRNAME/$LOCK_SUBDIR");
    return 1 unless -e $p;
    return 0 if -l $p;   # never unlink a symlinked file
    return unlink($p) ? 1 : 0;
}

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
# validate_capability(PROJECT_CANON, SESSION, CAP, KEY_HEX, NOW_EPOCH)
#   -> (ok, reason_code)
# Fail-closed: every unexpected condition returns ok == 0.
sub validate_capability {
    my ($project_canon, $session, $cap, $key_hex, $now) = @_;
    $now = time() unless defined $now;

    return (0, 'missing') unless ref($cap) eq 'HASH';
    return (0, 'no_key')  unless defined $key_hex && $key_hex =~ /^[0-9a-fA-F]{64}$/;

    my @required = qw(v project session task lock_owner fencing_generation issued_at
                      expires_at lock_expires_at lock_confirmed_at lock_confirmation mac);
    for my $f (@required) {
        return (0, "missing_field:$f") unless exists $cap->{$f};
    }
    return (0, 'unsupported_version') unless defined $cap->{v} && $cap->{v} =~ /^\d+$/ && $cap->{v} == $PROTOCOL_VERSION;

    for my $f (qw(project session task lock_owner lock_confirmation)) {
        my $v = $cap->{$f};
        return (0, "bad_field:$f") unless defined $v && !ref($v) && length $v;
    }
    return (0, 'bad_field:lock_confirmation')
        unless defined $cap->{lock_confirmation} && !ref($cap->{lock_confirmation})
            && $cap->{lock_confirmation} =~ /^(acquired|heartbeat)$/;
    for my $f (qw(fencing_generation issued_at expires_at lock_expires_at lock_confirmed_at)) {
        my $v = $cap->{$f};
        return (0, "bad_field:$f") unless defined $v && !ref($v) && $v =~ /^-?\d+$/;
    }
    my $mac = $cap->{mac};
    return (0, 'bad_mac') unless defined $mac && !ref($mac) && $mac =~ /^[0-9a-fA-F]{64}$/;

    # Integrity (tamper-evidence).
    my $expect = compute_mac($cap, $key_hex);
    return (0, 'mac_mismatch') unless lc($mac) eq lc($expect);

    # Binding.
    return (0, 'project_mismatch')
        unless defined $project_canon && length $project_canon
            && canonical_path($cap->{project}) eq $project_canon;
    return (0, 'session_mismatch') unless $cap->{session} eq $session;

    # Expiry: the capability must outlive the confirmation of the lock it was
    # issued under, and must never outlive the lock itself.
    return (0, 'expired') if $cap->{expires_at} <= $now;
    return (0, 'exceeds_lock') if $cap->{expires_at} > $cap->{lock_expires_at};
    return (0, 'confirmation_future') if $cap->{lock_confirmed_at} > $now;

    return (1, 'ok');
}

# validate_lock_state(PROJECT_CANON, SESSION, STATE, KEY_HEX, NOW_EPOCH)
#   -> (ok, reason_code)
# Fail-closed like validate_capability.
sub validate_lock_state {
    my ($project_canon, $session, $state, $key_hex, $now) = @_;
    $now = time() unless defined $now;

    return (0, 'missing') unless ref($state) eq 'HASH';
    return (0, 'no_key')  unless defined $key_hex && $key_hex =~ /^[0-9a-fA-F]{64}$/;

    my @required = qw(v project session task lock_owner fencing_generation
                      lock_expires_at lock_confirmed_at lock_confirmation updated_at mac);
    for my $f (@required) {
        return (0, "missing_field:$f") unless exists $state->{$f};
    }
    return (0, 'unsupported_version')
        unless defined $state->{v} && $state->{v} =~ /^\d+$/ && $state->{v} == $LOCK_STATE_VERSION;

    for my $f (qw(project session task lock_owner lock_confirmation)) {
        my $v = $state->{$f};
        return (0, "bad_field:$f") unless defined $v && !ref($v) && length $v;
    }
    return (0, 'bad_field:lock_confirmation')
        unless defined $state->{lock_confirmation} && !ref($state->{lock_confirmation})
            && $state->{lock_confirmation} =~ /^(acquired|heartbeat)$/;
    for my $f (qw(fencing_generation lock_expires_at lock_confirmed_at updated_at)) {
        my $v = $state->{$f};
        return (0, "bad_field:$f") unless defined $v && !ref($v) && $v =~ /^-?\d+$/;
    }
    my $mac = $state->{mac};
    return (0, 'bad_mac') unless defined $mac && !ref($mac) && $mac =~ /^[0-9a-fA-F]{64}$/;

    # Integrity (tamper-evidence).
    my $expect = compute_mac($state, $key_hex);
    return (0, 'mac_mismatch') unless lc($mac) eq lc($expect);

    # Binding.
    return (0, 'project_mismatch')
        unless defined $project_canon && length $project_canon
            && canonical_path($state->{project}) eq $project_canon;
    return (0, 'session_mismatch') unless $state->{session} eq $session;

    # The lock must still be valid; a stale sidecar is an unverifiable state.
    return (0, 'lock_expired') if $state->{lock_expires_at} <= $now;
    return (0, 'confirmation_future') if $state->{lock_confirmed_at} > $now;
    return (0, 'updated_future') if $state->{updated_at} > $now;

    return (1, 'ok');
}

# ---------------------------------------------------------------------------
# Protected-key read for the issuer (used by capability.pl)
# ---------------------------------------------------------------------------

1;
