#!/usr/bin/env perl
# project_context.pl — SessionStart handler.
#
# Contract (approved):
#   * Input:  ZCode SessionStart event JSON on stdin.
#   * Policy: always allow (exit 0). Emits a short project-context reminder on
#             stdout so the session starts with the Manifest conventions in
#             view. This is informational; it never blocks.
#   * Failure: any unexpected error exits non-zero; a SessionStart hook cannot
#             block, so a failure is recorded as a diagnostic only.
#
# Core modules only (JSON::PP). No shell. Stdout is the sole protocol channel;
# diagnostics go to stderr.

use strict;
use warnings;
use JSON::PP ();

# Read the event JSON from stdin (validated for well-formedness only).
{
    local $/;
    my $raw = <STDIN>;
    $raw = '' unless defined $raw;
    my $dec = eval { JSON::PP->new->utf8(0)->decode($raw) };
    unless (defined $dec && ref($dec) eq 'HASH') {
        print STDERR "project_context: malformed event input\n";
        exit 1;
    }
}

# Emit the project-context reminder as a plain-text protocol payload.
print "Manifest project: keep .manifest/manifest.yaml as the source of truth.\n";
print "Hook changes require a new ZCode session or /reload.\n";
exit 0;