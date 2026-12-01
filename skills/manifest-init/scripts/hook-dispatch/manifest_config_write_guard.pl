#!/usr/bin/env perl
# manifest_config_write_guard.pl — blocking PreToolUse handler.
#
# Contract (approved):
#   * Input:  ZCode PreToolUse event JSON on stdin.
#   * Policy: deny (exit 0 with protocol JSON) when the tool call would modify the Manifest
#             configuration files (.manifest/manifest.yaml or its checksum).
#             Allow (exit 0 with empty stdout) otherwise.
#   * Output: empty stdout on allow; on deny, a protocol JSON object with
#             hookSpecificOutput.permissionDecision = "deny" (exit 0).
#   * Failure: any unexpected error exits non-zero; for a blocking hook,
#             ZCode onError:"deny" then denies the operation.
#
# Core modules only (JSON::PP). No shell. Stdout is the sole protocol channel;
# diagnostics go to stderr.

use strict;
use warnings;
use JSON::PP ();

# The protected Manifest configuration files (basename match).
my @PROTECTED = ('manifest.yaml', 'manifest.yaml.checksum');

sub is_protected_path {
    my ($p) = @_;
    return 0 unless defined $p && length $p;
    # Normalize separators and take the basename.
    (my $base = $p) =~ s{.*/}{};
    $base =~ s{\\}{/}g;
    $base =~ s{.*/}{};
    for my $prot (@PROTECTED) {
        return 1 if $base eq $prot;
    }
    return 0;
}

sub deny {
    my ($reason) = @_;
    my $out = {
        hookSpecificOutput => {
            hookEventName          => 'PreToolUse',
            permissionDecision     => 'deny',
            permissionDecisionReason => $reason,
        },
    };
    # ZCode treats a non-zero hook exit as execution failure and applies the
    # generic onError fallback, hiding this policy reason. An explicit deny is
    # a successful protocol response: the deny decision is carried in stdout.
    print JSON::PP->new->canonical(1)->utf8(0)->encode($out), "\n";
    exit 0;
}

# Read the event JSON from stdin.
my $event;
{
    local $/;
    my $raw = <STDIN>;
    $raw = '' unless defined $raw;
    my $dec = eval { JSON::PP->new->utf8(0)->decode($raw) };
    unless (defined $dec && ref($dec) eq 'HASH') {
        # Malformed input: fail closed (non-zero, not 2). The dispatcher also
        # guards against this; a handler must never crash on bad input.
        print STDERR "manifest_config_write_guard: malformed event input\n";
        exit 1;
    }
    $event = $dec;
}

# Collect candidate file paths from the event. ZCode passes the tool name and
# its input; the file path appears under common keys. We check a small set of
# well-known locations so the guard is robust across field-name variants.
my @candidates;
if (ref($event->{tool_input}) eq 'HASH') {
    push @candidates, $event->{tool_input}{$_}
        for qw(file_path path filePath filename file);
}
push @candidates, $event->{$_} for qw(file_path path filePath);

for my $c (@candidates) {
    if (is_protected_path($c)) {
        deny("Manifest configuration file is protected: $c");
    }
}

# Not a protected write: allow.
exit 0;
