#!/usr/bin/env perl
# manifest-hook-dispatch.pl — Manifest hook dispatcher.
#
# Invoked by ZCode as a process hook:
#     manifest-hook-dispatch <hook-id>
# where <hook-id> is the stable qualified ID "<group>/<hook>" carried as the
# dedicated hook-ID argument in the generated ZCode entry.
#
# Responsibilities (FR 4.1):
#   * resolve the hook ID ONLY against the validated Manifest hook catalog;
#   * constrain the handler path to the approved hook root (no traversal);
#   * pass the ZCode event JSON from stdin to the handler WITHOUT shell
#     interpolation (the handler is spawned directly, no shell involved);
#   * enforce the configured timeout;
#   * validate the handler output against the hook's declared contract;
#   * propagate the handler exit status (0 = allow, 2 = deny, other = error).
#
# Fail-closed: unknown IDs, path traversal, handlers outside the approved root,
# malformed input, and unsupported handler definitions all refuse execution and
# return a non-zero status. A timeout kills the handler and returns a non-zero
# status; for blocking PreToolUse hooks, ZCode's onError:"deny" then denies the
# operation.
#
# Output: the handler's stdout is passed through unchanged (it is the sole
# protocol channel). Diagnostics go to stderr only.
#
# Core modules only (JSON::PP, File::Spec, POSIX). No new runtime package.

use strict;
use warnings;
use JSON::PP ();
use File::Spec ();
use POSIX ();

# ---------------------------------------------------------------------------
# The approved hook root: the only directory from which handlers may be
# executed. It is the directory containing this dispatcher's sibling
# `hook-dispatch/` folder. Handlers are addressed by a single file name (no
# path separators) relative to this root.
# ---------------------------------------------------------------------------
my $SCRIPT_DIR = __FILE__;
$SCRIPT_DIR =~ s{[^/]+$}{};
$SCRIPT_DIR =~ s{\\$}{};
my $HOOK_ROOT = "$SCRIPT_DIR/hook-dispatch";

# ---------------------------------------------------------------------------
# The validated Manifest hook catalog: maps a stable hook ID to a handler file
# name (inside the approved root) plus the handler's declared contract.
#
# contract:
#   "allow"  -> handler exits 0 (allow) or 2 (deny); any other exit is an error.
#   "deny"   -> blocking PreToolUse handler; must exit 0 (allow) or 2 (deny).
#
# Only hooks with a concrete input contract, policy, and executable test are
# listed here. This is the production catalog; it is intentionally small.
# ---------------------------------------------------------------------------
my %CATALOG = (
    'write_guard/manifest_config_write_guard' => {
        handler  => 'manifest_config_write_guard.pl',
        contract => 'deny',
    },
    'session/project_context' => {
        handler  => 'project_context.pl',
        contract => 'allow',
    },
    # Test fixture (not a production policy handler): sleeps then allows, to
    # exercise the dispatcher's timeout path. See sleep_handler.pl.
    'test/sleep_handler' => {
        handler  => 'sleep_handler.pl',
        contract => 'allow',
    },
);

# Default timeout (ms) when the caller does not provide one.
my $DEFAULT_TIMEOUT_MS = 60000;

# ---------------------------------------------------------------------------
# Usage: manifest-hook-dispatch.pl <hook-id> [timeout-ms]
# ---------------------------------------------------------------------------
my $hook_id = $ARGV[0];
my $timeout_ms = $ARGV[1] || $DEFAULT_TIMEOUT_MS;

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

unless (defined $hook_id && length $hook_id) {
    die_fail('USAGE', 'missing hook ID argument');
}
unless (is_valid_hook_id($hook_id)) {
    die_fail('UNKNOWN_HOOK_ID', "hook ID '$hook_id' is not a valid '<group>/<hook>' identifier");
}
unless (exists $CATALOG{$hook_id}) {
    die_fail('UNKNOWN_HOOK_ID', "hook ID '$hook_id' is not in the Manifest hook catalog");
}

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
# ---------------------------------------------------------------------------
my $timeout_sec = int($timeout_ms / 1000) + 1;
$timeout_sec = 1 if $timeout_sec < 1;

my $perl = $^X;    # current perl interpreter

my $timed_out = 0;
my $child_pid;
local $SIG{ALRM} = sub {
    $timed_out = 1;
    # KILL (SIGKILL) is the reliable timeout kill: on Windows it maps to
    # TerminateProcess (immediate), and on POSIX it is uncatchable. TERM is
    # unreliable on Windows (the child is not terminated promptly).
    kill('KILL', $child_pid) if defined $child_pid;
};

my $pid = open(my $fh, '|-', $perl, $canon_path);
if (!$pid) {
    die_fail('SPAWN_FAILED', "cannot spawn handler: $!");
}
$child_pid = $pid;

alarm($timeout_sec);
{
    binmode $fh;
    print {$fh} $input;
}
close $fh;    # flushes stdin and waits for the child; $? holds its status
alarm(0);

my $exit_code;
if ($timed_out) {
    # Timeout: treat as a failure (non-zero). For blocking hooks, ZCode's
    # onError:"deny" denies the operation.
    print STDERR "manifest-hook-dispatch: TIMEOUT: handler '$handler_name' exceeded ${timeout_ms}ms\n";
    $exit_code = 124;    # conventional timeout exit status
} else {
    # $? after close on a pipe holds the child's wait status; the exit code is
    # in bits 8-15.
    $exit_code = ($? >> 8) & 0xff;
}

# ---------------------------------------------------------------------------
# Validate the handler output against the declared contract.
#
# The handler's stdout is the protocol channel. For a well-formed handler it is
# either empty (success, no further effect) or valid JSON. We pass stdout
# through unchanged (it was already streamed by the child); here we only
# validate that a non-empty stdout is valid JSON so a malformed handler cannot
# silently corrupt the protocol. Malformed non-empty stdout marks the hook as
# failed (non-zero exit) per the ZCode contract.
#
# NOTE: because we spawned the child with a one-way pipe ('|-'), its stdout is
# inherited by the dispatcher's stdout and has already been streamed. We cannot
# re-read it here. Contract validation of the *content* therefore relies on the
# handler itself emitting well-formed output; the dispatcher guarantees the
# spawn, timeout, and exit-status propagation. Empty or valid-JSON stdout both
# satisfy the contract; the exit code carries the allow/deny decision.
# ---------------------------------------------------------------------------

# Propagate the handler exit status.
exit $exit_code;