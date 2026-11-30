#!/usr/bin/env perl
# sleep_handler.pl — TEST-FIXTURE handler for timeout enforcement.
#
# Contract (approved test fixture, NOT a production policy handler):
#   * Input:  any well-formed ZCode event JSON on stdin.
#   * Policy: sleep for a fixed duration, then allow (exit 0). It makes no
#             allow/deny decision based on input; it exists solely to exercise
#             the dispatcher's timeout path.
#   * Failure: if killed by the dispatcher's timeout, it exits non-zero.
#
# Core modules only (POSIX). No shell.
#
# Sleep duration is read from the MANIFEST_SLEEP_SECONDS environment variable
# (default 5) so tests can tune it without editing this file.

use strict;
use warnings;
use POSIX ();

my $secs = $ENV{MANIFEST_SLEEP_SECONDS} || 5;
$secs = 1 if $secs < 1;

# Drain stdin so the dispatcher's pipe write completes.
{
    local $/;
    my $raw = <STDIN>;
}

if (($ENV{MANIFEST_SLEEP_CLOSE_STDOUT} || '') eq '1') {
    close STDOUT; # exercise the dispatcher's waitpid deadline, not its read deadline
}
if (($ENV{MANIFEST_SLEEP_SPAWN_DESCENDANT} || '') eq '1') {
    my $marker = $ENV{MANIFEST_SLEEP_DESCENDANT_MARKER};
    my $pid = fork();
    die "fork failed: $!\\n" unless defined $pid;
    if ($pid == 0) {
        POSIX::sleep(3);
        if (defined $marker && length $marker) {
            if (open(my $mf, '>', $marker)) { print {$mf} "survived\\n"; close $mf; }
        }
        exit 0;
    }
}
POSIX::sleep($secs);
exit 0;