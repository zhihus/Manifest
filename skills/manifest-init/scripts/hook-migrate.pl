#!/usr/bin/env perl
# hook-migrate.pl — explicit, checksum-safe migration for existing
# format_version 1 configurations that have NO `hooks:` section (FR 3.2).
#
# Usage:  hook-migrate.pl [manifest.yaml] [checksum-file]
#         defaults: .manifest/manifest.yaml  .manifest/manifest.yaml.checksum
#
# The migration is NEVER implicit: this script IS the explicit request. It is
# not called by install.sh or any other script. Legacy configurations remain
# byte-identical until this script is run deliberately.
#
# Steps (in order):
#   1. Verify the existing checksum. On mismatch ABORT (CHECKSUM_MISMATCH)
#      without writing anything.
#   2. If a top-level `hooks:` section already exists, ABORT
#      (HOOKS_ALREADY_PRESENT) — migration is idempotent, never double-migrates.
#   3. Append a safe default `hooks:` policy (all disabled) at the end of the
#      file. The exact policy is a clearly-marked placeholder pending approval.
#   4. Recompute and write the checksum to match the new file content.
#
# Preservation: every pre-existing byte is kept. The only changes are the
# appended `hooks:` section and the recomputed checksum.
#
# Output (stdout, JSON, core JSON::PP):
#   success: {"status":"migrated","added":"hooks section","checksum_updated":true}
#   abort:   {"status":"aborted","errors":["<CODE>: <message>",...]}  (exit 1)
#
# Error codes: CHECKSUM_MISMATCH, HOOKS_ALREADY_PRESENT, CONFIG_UNSUPPORTED,
#              CHECKSUM_MISSING, IO_ERROR.
#
# No YAML parser is available; a minimal line-based scan is used (core modules
# only: JSON::PP, Digest::SHA).

use strict;
use warnings;
use JSON::PP ();
use Digest::SHA ();

my $manifest_path = $ARGV[0] || '.manifest/manifest.yaml';
my $checksum_path = $ARGV[1] || '.manifest/manifest.yaml.checksum';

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
# Read the manifest as raw bytes (byte-for-byte preservation).
# ---------------------------------------------------------------------------
my $raw;
{
    if (!-f $manifest_path) {
        abort(['IO_ERROR: file not found: ' . $manifest_path]);
    }
    open(my $fh, '<:raw', $manifest_path)
        or abort(['IO_ERROR: cannot read ' . $manifest_path . ": $!"]);
    local $/;
    $raw = <$fh>;
    close $fh;
}

# ---------------------------------------------------------------------------
# 1. Verify the existing checksum BEFORE any write.
#    Checksum file format: "sha256sum:<hash>\n"
# ---------------------------------------------------------------------------
{
    if (!-f $checksum_path) {
        abort(['CHECKSUM_MISSING: ' . $checksum_path]);
    }
    open(my $fh, '<:raw', $checksum_path)
        or abort(['IO_ERROR: cannot read ' . $checksum_path . ": $!"]);
    local $/;
    my $csum = <$fh>;
    close $fh;
    $csum =~ s/\r?\n$//;

    my ($expected);
    if ($csum =~ /^sha256sum:\s*([0-9a-fA-F]+)\s*$/) {
        $expected = lc $1;
    } else {
        abort(['CHECKSUM_MISMATCH: malformed checksum file ' . $checksum_path]);
    }

    my $actual = Digest::SHA::sha256_hex($raw);
    if ($actual ne $expected) {
        abort(['CHECKSUM_MISMATCH: ' . $manifest_path]);
    }
}

# ---------------------------------------------------------------------------
# 2. Idempotent guard: abort if a top-level `hooks:` section already exists.
#    A top-level key sits at column 0; a nested `hooks:` (under a group) is
#    indented and must NOT trigger the guard.
# ---------------------------------------------------------------------------
my $has_hooks = 0;
for my $line (split /\n/, $raw) {
    if ($line =~ /^hooks:\s*(#.*)?$/) {
        $has_hooks = 1;
        last;
    }
}
if ($has_hooks) {
    abort(['HOOKS_ALREADY_PRESENT: top-level hooks: section already exists']);
}

# ---------------------------------------------------------------------------
# 3. Require format_version 1 (the only schema this migration understands).
# ---------------------------------------------------------------------------
if ($raw !~ /^format_version:\s*1\s*(#.*)?$/m) {
    abort(['CONFIG_UNSUPPORTED: format_version 1 required']);
}

# ---------------------------------------------------------------------------
# 4. Build the safe default `hooks:` policy.
#    All switches are false: the installer never infers or silently enables a
#    hook. The exact policy is a placeholder pending user approval.
# ---------------------------------------------------------------------------
my $section = <<"SECTION";
hooks:
  # default policy: pending approval
  groups:
    session:
      enabled: false
      hooks:
        project_context:
          enabled: false
          event: SessionStart
          depends_on: []
SECTION

# Ensure the existing content ends with a newline so the appended section
# starts on its own line (install.sh-generated files already do).
my $new_raw = $raw;
$new_raw .= "\n" unless $new_raw =~ /\n\z/;
$new_raw .= $section;

# ---------------------------------------------------------------------------
# 5. Write the updated manifest and the recomputed checksum.
#    Both writes are atomic (write temp, rename) so a failure never leaves a
#    half-written file.
# ---------------------------------------------------------------------------
sub atomic_write {
    my ($path, $data) = @_;
    my ($dir) = $path =~ m{^(.*)/[^/]+$};
    $dir = '.' unless defined $dir && length $dir;
    my $tmp = "$dir/.hook-migrate.$$";
    open(my $fh, '>:raw', $tmp)
        or die "cannot create temp file $tmp: $!";
    print {$fh} $data or die "write failed: $!";
    close $fh or die "close failed: $!";
    rename($tmp, $path) or do {
        unlink $tmp;
        die "rename failed: $!";
    };
}

atomic_write($manifest_path, $new_raw);

my $new_hash = Digest::SHA::sha256_hex($new_raw);
atomic_write($checksum_path, "sha256sum:$new_hash\n");

emit({
    status           => 'migrated',
    added            => 'hooks section',
    checksum_updated => JSON::PP::true,
});