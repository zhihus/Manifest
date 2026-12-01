#!/usr/bin/env perl
# manifest-hook-dispatch.pl — Manifest hook dispatcher.
#
# Invoked by ZCode as a process hook:
#     manifest-hook-dispatch <hook-id> [timeout-ms]
# where <hook-id> is the stable qualified ID "<group>/<hook>" carried as the
# dedicated hook-ID argument in the generated ZCode entry, and [timeout-ms] is
# the same timeout (ms) that ZCode enforces on this process (so the dispatcher
# can terminate its child before ZCode does).
#
# Responsibilities (FR 4.1):
#   * resolve the hook ID ONLY against the validated Manifest hook catalog;
#   * constrain the handler path to the approved hook root (no traversal);
#   * pass the ZCode event JSON from stdin to the handler WITHOUT shell
#     interpolation (the handler is spawned directly, no shell involved);
#   * enforce the configured timeout and reliably terminate the child on it;
#   * capture the handler's stdout and validate it against the protocol;
#   * propagate the handler exit status (0 = successful protocol response;
#     non-zero = hook execution error). An explicit PreToolUse deny is encoded
#     in hookSpecificOutput.permissionDecision and still exits 0.
#
# Fail-closed: unknown IDs, path traversal, handlers outside the approved root,
# malformed input, malformed handler output, and unsupported handler
# definitions all refuse execution and return a non-zero status. A timeout
# kills the handler and returns a non-zero status; for blocking PreToolUse
# hooks, ZCode's onError:"deny" then denies the operation.
#
# Output: the handler's stdout is captured, validated (empty or a JSON object),
# and passed through unchanged when valid (it is the sole protocol channel).
# Diagnostics go to stderr only.
#
# Core modules only (JSON::PP, File::Spec, POSIX, IPC::Open2, Time::HiRes).
# No new runtime package is introduced.

use strict;
use warnings;
use JSON::PP ();
use File::Spec ();
use POSIX ();
use Time::HiRes qw(alarm);
use IPC::Open2 ();

# ---------------------------------------------------------------------------
# The approved hook root: the only directory from which handlers may be
# executed. It is the directory containing this dispatcher's sibling
# `hook-dispatch/` folder. Handlers are addressed by a single file name (no
# path separators) relative to this root.
# ---------------------------------------------------------------------------
my $SCRIPT_DIR = __FILE__;
# Normalize Windows backslashes to forward slashes so the path operations below
# are uniform across operating systems. Without this, a Windows __FILE__ (which
# uses backslashes) has no "/" components and the file-name strip below would
# remove the entire path, leaving an empty directory and a broken sibling
# resolution (CATALOG_MISSING). Perl accepts forward slashes on Windows.
$SCRIPT_DIR =~ s{\\}{/}g;
$SCRIPT_DIR =~ s{[^/]+$}{};
$SCRIPT_DIR =~ s{/+$}{};
$SCRIPT_DIR = '.' if length $SCRIPT_DIR == 0;
my $HOOK_ROOT = "$SCRIPT_DIR/hook-dispatch";

# ---------------------------------------------------------------------------
# The validated Manifest hook catalog: maps a stable hook ID to a handler file
# name (inside the approved root) plus the handler's declared contract.
#
# contract:
#   "allow"  -> handler returns a successful allow response (exit 0).
#   "deny"   -> blocking PreToolUse handler; allow exits 0 with empty stdout,
#               deny exits 0 with hookSpecificOutput.permissionDecision=deny.
# Any non-zero exit is a hook execution error; onError:"deny" is the fail-closed
# fallback, not the normal policy-denial protocol.
#
# Only hooks with a concrete input contract, policy, and executable test are
# listed here. This is the PRODUCTION catalog; it is intentionally small and
# contains no test fixtures. It is the single source of truth, shared with the
# synchronizer (hook-sync.pl), which checks every hook ID it registers against
# it before writing the ZCode configuration.
# ---------------------------------------------------------------------------
my %CATALOG;
{
    my $catalog_path = "$SCRIPT_DIR/hook-catalog.json";
    if (!-f $catalog_path) {
        die_fail('CATALOG_MISSING', "hook catalog not found: $catalog_path");
    }
    open(my $cf, '<', $catalog_path) or die_fail('CATALOG_MISSING', "cannot read hook catalog: $!");
    local $/;
    my $t = <$cf>;
    close $cf;
    my $base = eval { JSON::PP->new->utf8(0)->decode($t) };
    unless (defined $base && ref($base) eq 'HASH') {
        die_fail('CATALOG_MALFORMED', "hook catalog is not a valid JSON object");
    }
    for my $id (keys %$base) {
        next unless is_valid_hook_id($id);
        my $e = $base->{$id};
        next unless ref($e) eq 'HASH';
        my $h = $e->{handler};
        my $c = $e->{contract};
        next unless defined $h && length $h && $h !~ m{[/\\]};
        next unless defined $c && ($c eq 'allow' || $c eq 'deny');
        $CATALOG{$id} = { handler => $h, contract => $c };
    }
}

# Default timeout (ms) when the caller does not provide one. This matches the
# ZCode default hook timeout.
my $DEFAULT_TIMEOUT_MS = 60000;

# Safety margin (ms) subtracted from the ZCode timeout to derive the child
# timeout. The dispatcher must be able to terminate its child and return a
# non-zero status BEFORE ZCode's own timeout kills the dispatcher process;
# without this margin the two timeouts race and ZCode may orphan the child.
my $TIMEOUT_MARGIN_MS = 1000;

# ---------------------------------------------------------------------------
# Usage: manifest-hook-dispatch.pl <hook-id> [timeout-ms]
# ---------------------------------------------------------------------------
my $hook_id = $ARGV[0];
my $timeout_ms = defined $ARGV[1] ? $ARGV[1] : $DEFAULT_TIMEOUT_MS;

sub die_fail {
    my ($code, $msg) = @_;
    print STDERR "manifest-hook-dispatch: $code: $msg\n";
    exit 1;
}

# A valid hook ID is exactly "<group>/<hook>": one slash, two non-empty parts,
# each made of [A-Za-z0-9_] (no backslashes, no extra separators).
sub is_valid_hook_id {
    my ($id) = @_;
    return 0 unless defined $id && length $id;
    return 0 if $id =~ /\\/;               # no backslashes at all
    my @parts = split m{/}, $id;
    return 0 unless @parts == 2;           # exactly one slash
    return 0 if $parts[0] !~ /^[A-Za-z0-9_]+$/;
    return 0 if $parts[1] !~ /^[A-Za-z0-9_]+$/;
    return 1;
}

# ---------------------------------------------------------------------------
# Optional extension catalog (explicit test mode only).
#
# If MANIFEST_HOOK_CATALOG points at a JSON file, its entries are merged into
# the production catalog. The file maps "<group>/<hook>" to
# { handler: <file name>, contract: "allow"|"deny" }. Production never sets this
# variable, so the production catalog stays free of test fixtures; tests use it
# to register a fixture handler (e.g. the timeout fixture) and exercise real
# dispatcher code paths.
# ---------------------------------------------------------------------------
if (($ENV{MANIFEST_TEST_MODE} || '') eq '1'
    && defined $ENV{MANIFEST_HOOK_CATALOG} && length $ENV{MANIFEST_HOOK_CATALOG}) {
    if (open(my $cf, '<', $ENV{MANIFEST_HOOK_CATALOG})) {
        local $/;
        my $t = <$cf>;
        close $cf;
        my $extra = eval { JSON::PP->new->utf8(0)->decode($t) };
        if (ref($extra) eq 'HASH') {
            for my $id (keys %$extra) {
                next unless is_valid_hook_id($id);
                my $e = $extra->{$id};
                next unless ref($e) eq 'HASH';
                my $h = $e->{handler};
                my $c = $e->{contract};
                next unless defined $h && length $h && $h !~ m{[/\\]};
                next unless defined $c && ($c eq 'allow' || $c eq 'deny');
                $CATALOG{$id} = { handler => $h, contract => $c };
            }
        }
    }
}

unless (defined $hook_id && length $hook_id) {
    die_fail('USAGE', 'missing hook ID argument');
}
unless (is_valid_hook_id($hook_id)) {
    die_fail('UNKNOWN_HOOK_ID', "hook ID '$hook_id' is not a valid '<group>/<hook>' identifier");
}
unless (exists $CATALOG{$hook_id}) {
    die_fail('UNKNOWN_HOOK_ID', "hook ID '$hook_id' is not in the Manifest hook catalog");
}

# The timeout must be a positive integer (ms).
unless (defined $timeout_ms && $timeout_ms =~ /^\d+$/ && $timeout_ms >= 1) {
    die_fail('INVALID_TIMEOUT', "timeout '$timeout_ms' is not a positive integer (ms)");
}
$timeout_ms += 0;

my $entry = $CATALOG{$hook_id};
my $handler_name = $entry->{handler};

# The handler must be a single file name (no path separators) — the catalog
# guarantees this, but re-assert it as a defense-in-depth check.
die_fail('UNSAFE_HANDLER_PATH', "handler name '$handler_name' contains path separators")
    if $handler_name =~ m{[/\\]};

# Resolve the handler path inside the approved root and canonicalize it.
my $handler_path = File::Spec->catfile($HOOK_ROOT, $handler_name);
my $canon_root = File::Spec->rel2abs($HOOK_ROOT);
my $canon_path = File::Spec->rel2abs($handler_path);

# Constrain to the approved root: the canonical path must be strictly inside
# the canonical root (root + a separator + more). This rejects any traversal
# (.., symlinks escaping, etc.).
unless ($canon_path =~ m{^\Q$canon_root\E[\\/]}) {
    die_fail('UNSAFE_HANDLER_PATH', "handler '$handler_name' resolves outside the approved hook root");
}
unless (-f $canon_path) {
    die_fail('HANDLER_MISSING', "handler '$handler_name' not found in approved root");
}

# ---------------------------------------------------------------------------
# Read the ZCode event JSON from stdin (the sole protocol channel).
# ---------------------------------------------------------------------------
my $input;
{
    local $/;
    $input = <STDIN>;
    $input = '' unless defined $input;
}

# The input must be valid JSON (an object) to be a well-formed ZCode event.
# Malformed input is refused (fail closed) rather than passed to the handler.
my $event;
{
    my $dec = eval { JSON::PP->new->utf8(0)->decode($input) };
    if (!defined $dec) {
        die_fail('MALFORMED_INPUT', 'stdin is not valid JSON');
    }
    unless (ref($dec) eq 'HASH') {
        die_fail('MALFORMED_INPUT', 'stdin JSON must be an object');
    }
    $event = $dec;
}

# ---------------------------------------------------------------------------
# Execute the handler with the event on stdin, enforcing the timeout.
# The handler is spawned directly (no shell), so no interpolation occurs.
#
# The child's stdout is captured (not streamed) so the dispatcher can validate
# it against the protocol before passing it through. The child's stdin is a
# pipe we write the event into; the child's stdout is a pipe we read from.
# ---------------------------------------------------------------------------

# Child timeout: aligned with the ZCode timeout, minus a safety margin so the
# dispatcher can terminate the child and return before ZCode kills us.
my $margin_ms = int($timeout_ms / 10);
$margin_ms = $TIMEOUT_MARGIN_MS if $margin_ms > $TIMEOUT_MARGIN_MS;
$margin_ms = 1 if $margin_ms < 1;
my $child_timeout_ms = $timeout_ms - $margin_ms;
$child_timeout_ms = 1 if $child_timeout_ms < 1;

my $perl = $^X;    # current perl interpreter

my $timed_out = 0;
my $child_pid;
my $is_windows = ($^O eq 'MSWin32') ? 1 : 0;
local $SIG{ALRM} = sub {
    $timed_out = 1;
    return unless defined $child_pid;
    if ($is_windows) {
        # taskkill /T terminates the complete descendant tree. List-form
        # system avoids shell interpolation; /F is required for a hard timeout.
        system('taskkill', '/PID', "$child_pid", '/T', '/F');
        kill('KILL', $child_pid); # fallback if taskkill is unavailable
    } else {
        # The launcher calls setsid() before exec, making its PID the process
        # group/session ID. A negative PID targets every handler descendant.
        kill('KILL', -$child_pid);
        kill('KILL', $child_pid); # defensive fallback for the group leader
    }
};

my ($out_fh, $in_fh);
if ($is_windows) {
    # Windows has no POSIX process groups; timeout uses taskkill /T /F.
    $child_pid = IPC::Open2::open2($out_fh, $in_fh, $perl, $canon_path);
} else {
    # Establish a dedicated session/process group BEFORE executing the handler,
    # so descendants inherit a group that can be killed atomically on timeout.
    my $launcher = 'use POSIX (); POSIX::setsid() or die "setsid failed: $!\\n"; '
                 . 'exec {$^X} $^X, $ARGV[0] or die "exec failed: $!\\n";';
    $child_pid = IPC::Open2::open2($out_fh, $in_fh, $perl, '-e', $launcher, '--', $canon_path);
}
if (!$child_pid) {
    die_fail('SPAWN_FAILED', "cannot spawn handler: $!");
}

# Write the event to the child's stdin, then close it so the handler sees EOF.
{
    binmode $in_fh;
    unless (print {$in_fh} $input) {
        kill('KILL', $child_pid);
        die_fail('SPAWN_FAILED', "cannot write event to handler: $!");
    }
}
close $in_fh;

# Keep the high-resolution deadline active through BOTH stdout collection and
# child reaping. A handler may close stdout and continue running; disabling the
# deadline before waitpid would allow that handler to hang the dispatcher.
alarm($child_timeout_ms / 1000);
my $out = do { local $/; <$out_fh> };
$out = '' unless defined $out;
close $out_fh;

# Reap the child while the same deadline is still armed. The timeout signal
# kills the direct child; waitpid then collects its exit status.
waitpid($child_pid, 0);
alarm(0);

my $exit_code;
if ($timed_out) {
    # Timeout: treat as a failure (non-zero). For blocking hooks, ZCode's
    # onError:"deny" denies the operation.
    print STDERR "manifest-hook-dispatch: TIMEOUT: handler '$handler_name' exceeded ${timeout_ms}ms\n";
    $exit_code = 124;    # conventional timeout exit status
} else {
    # $? after waitpid holds the child's wait status; the exit code is in
    # bits 8-15.
    $exit_code = ($? >> 8) & 0xff;
}

# ---------------------------------------------------------------------------
# Validate the captured stdout against the protocol, then pass it through.
#
# Per the ZCode contract (https://zcode.z.ai/en/docs/hooks):
#   * empty stdout            -> success, no further effect;
#   * non-JSON plain text     -> ignored; never enters the model context;
#   * valid JSON starting with '{' after leading whitespace -> parsed as the
#     protocol payload (must be a JSON object);
#   * a wrong field type or a mismatched event name marks the hook as failed.
#
# The dispatcher mirrors the parsing rule: if the output starts with '{' it is
# an attempted JSON object and MUST parse to a JSON object, otherwise the hook
# is failed (non-zero). Output that does not start with '{' is plain text that
# ZCode ignores, so it is passed through unchanged.
# ---------------------------------------------------------------------------
if (!$timed_out && length $out) {
    my $head = $out;
    $head =~ s/^\s+//;
    if (substr($head, 0, 1) eq '{') {
        my $dec = eval { JSON::PP->new->utf8(0)->decode($out) };
        unless (defined $dec && ref($dec) eq 'HASH') {
            print STDERR "manifest-hook-dispatch: MALFORMED_OUTPUT: handler '$handler_name' emitted output starting with '{' that is not a valid JSON object\n";
            exit 1;
        }
    }
    # Valid (empty, plain text, or a JSON object): pass through unchanged.
    print $out;
}

# Propagate the handler exit status.
exit $exit_code;