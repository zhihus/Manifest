#!/usr/bin/env perl
# fixture_handler.pl — TEST-FIXTURE handler for dispatcher protocol tests.
#
# Contract (approved test fixture, NOT a production policy handler):
#   * Input:  any well-formed ZCode event JSON on stdin.
#   * Policy: emits a fixed stdout payload chosen by the MANIFEST_FIXTURE_MODE
#             environment variable, then exits 0. It makes no allow/deny
#             decision; it exists solely to exercise the dispatcher's stdout
#             capture and protocol-validation path.
#
# Modes (MANIFEST_FIXTURE_MODE):
#   bad_json  -> prints a string that starts with '{' but is not a valid JSON
#                object (the dispatcher must reject it and exit non-zero).
#   plain     -> prints plain text (the dispatcher passes it through; ZCode
#                ignores non-JSON output).
#   json_obj  -> prints a valid JSON object (the dispatcher passes it through).
#   (default) -> prints nothing (empty stdout = success).
#
# Core modules only (JSON::PP). No shell.

use strict;
use warnings;
use JSON::PP ();

my $mode = $ENV{MANIFEST_FIXTURE_MODE} || '';

# Drain stdin so the dispatcher's pipe write completes.
{
    local $/;
    my $raw = <STDIN>;
}

if ($mode eq 'bad_json') {
    # Starts with '{' but is not a valid JSON object. The dispatcher's
    # protocol validation must reject this and exit non-zero.
    print "{this is not valid json\n";
}
elsif ($mode eq 'plain') {
    # Plain text: ZCode ignores non-JSON output, so the dispatcher passes it
    # through unchanged.
    print "fixture plain-text output\n";
}
elsif ($mode eq 'json_obj') {
    # A valid JSON object: the dispatcher passes it through unchanged.
    print JSON::PP->new->canonical(1)->utf8(0)->encode({ decision => 'allow' }), "\n";
}

exit 0;