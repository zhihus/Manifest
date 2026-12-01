#!/usr/bin/env bash
# test-hook-deploy.sh — regression suite for the project-local hook deployment
# performed by hook-sync.pl. Verifies that a synced project becomes
# self-contained and that the dispatcher actually launches from the deployed
# location on both operating systems:
#
#   * deployment: the dispatcher (.pl), the Unix entry point, the Windows .cmd
#     wrapper, the catalog, and the handler root are written under
#     <project>/.zcode/hooks/;
#   * command resolution: the generated command uses the ${ZCODE_PROJECT_DIR}
#     template variable and the OS-appropriate entry-point form (never a bare
#     PATH command);
#   * idempotence: a second sync with no change rewrites nothing and converges
#     the report to "unchanged";
#   * update: changing the source dispatcher propagates into the deployment and
#     then converges again;
#   * ownership: a project-local dispatcher entry (Unix and Windows forms) is
#     recognized as Manifest-owned; the bare form is also recognized;
#   * launch: the deployed dispatcher runs from a project path containing
#     spaces and non-standard characters, resolving its sibling catalog and
#     handler root without any PATH lookup — SessionStart allows (exit 0),
#     PreToolUse allows (exit 0) on a safe path and returns a structured deny
#     (exit 0 + permissionDecision=deny) on a protected path.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); SYNC=$ROOT/scripts/hook-sync.pl
TMP=$(mktemp -d); trap 'chmod -R u+w "$TMP" 2>/dev/null || true; rm -rf "$TMP"' EXIT; fails=0

# Host OS detection, mirroring the synchronizer's own $^O / $ENV{OS} logic.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) HOST_OS=windows ;;
  *)                    HOST_OS=unix ;;
esac
if [[ "$HOST_OS" == windows ]]; then
  EXPECTED_COMMAND='${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd'
else
  EXPECTED_COMMAND='${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch'
fi

# A project path containing spaces and non-standard characters. The characters
# are deliberately chosen to be codepage-safe on Windows (parentheses, plus,
# underscore) so the path survives the MSYS <-> native round-trip used to
# launch the Windows entry point; a non-ASCII character would be mangled by the
# console codepage before the dispatcher ever runs.
PROJ="$TMP/deploy test (v2)+extra_chars"

write_manifest() {
  mkdir -p "$1/.manifest"
  cat >"$1/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: true
          event: SessionStart
          depends_on: []
    write_guard:
      enabled: true
      hooks:
        manifest_config_write_guard:
          enabled: true
          event: PreToolUse
          matcher: "Write|Edit"
          on_error: deny
          depends_on: [project_context]
YAML
}

run(){ perl "$SYNC" "$1/.manifest/manifest.yaml" "$1/.zcode/config.json"; }

# md5_lf PATH — md5 of the file with CRLF normalized to LF. The deployed Perl
# artifacts are LF by contract, so comparisons against the (possibly CRLF on a
# Windows checkout) source must normalize line endings first.
md5_lf(){ perl -MDigest::MD5 -e '
  local $/; open my $f, "<:raw", $ARGV[0] or die "$ARGV[0]: $!";
  my $d = <$f>; close $f; $d =~ s/\r\n/\n/g;
  print Digest::MD5::md5_hex($d);
' "$1"; }

# md5_raw PATH — md5 of the file bytes exactly as stored.
md5_raw(){ perl -MDigest::MD5 -e '
  local $/; open my $f, "<:raw", $ARGV[0] or die "$ARGV[0]: $!";
  my $d = <$f>; close $f; print Digest::MD5::md5_hex($d);
' "$1"; }

# has_crlf PATH — exit 0 if the file contains a CRLF byte sequence.
has_crlf(){ perl -e 'local $/; open my $f,"<:raw",$ARGV[0] or exit 2; my $d=<$f>; exit(($d =~ /\r\n/) ? 0 : 1)' "$1"; }

jget(){ perl -MJSON::PP -e '
  my ($file, $path) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d;
  my $v = $d;
  for my $k (split /\./, $path) {
    if (ref($v) eq "HASH") { exit 2 unless exists $v->{$k}; $v = $v->{$k}; }
    elsif (ref($v) eq "ARRAY") { exit 2 unless $k =~ /^\d+$/ && $k <= $#$v; $v = $v->[$k]; }
    else { exit 2; }
  }
  if (ref($v) eq "HASH" || ref($v) eq "ARRAY") {
    print JSON::PP->new->canonical(1)->utf8(0)->encode($v), "\n";
  } elsif (JSON::PP::is_bool($v)) { print $v ? "true" : "false", "\n"; }
  else { print $v, "\n"; }
' "$1" "$2"; }

# --- 1. fresh install deploys the full, self-contained hook runtime ---
write_manifest "$PROJ"
out=$(run "$PROJ") || { echo "FAIL deploy exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"status":"ok"' || { echo "FAIL deploy status"; fails=$((fails+1)); }
for f in manifest-hook-dispatch manifest-hook-dispatch.pl manifest-hook-dispatch.cmd \
         hook-catalog.json hook-dispatch/project_context.pl \
         hook-dispatch/manifest_config_write_guard.pl; do
  [[ -f "$PROJ/.zcode/hooks/$f" ]] || { echo "FAIL deploy missing $f"; fails=$((fails+1)); }
done
for f in fixture_handler.pl sleep_handler.pl; do
  [[ ! -e "$PROJ/.zcode/hooks/hook-dispatch/$f" ]] || { echo "FAIL test fixture leaked into deployment: $f"; fails=$((fails+1)); }
done
[[ -x "$PROJ/.zcode/hooks/manifest-hook-dispatch" ]] || { echo "FAIL unix entry not executable"; fails=$((fails+1)); }

# Regression: clean only identical legacy fixture copies, preserve user files.
cp "$ROOT/scripts/hook-dispatch/fixture_handler.pl" "$PROJ/.zcode/hooks/hook-dispatch/fixture_handler.pl"
cp "$ROOT/scripts/hook-dispatch/sleep_handler.pl" "$PROJ/.zcode/hooks/hook-dispatch/sleep_handler.pl"
printf 'user-owned extension\n' >"$PROJ/.zcode/hooks/hook-dispatch/local-extension.pl"
run "$PROJ" >/dev/null || { echo "FAIL fixture cleanup resync"; fails=$((fails+1)); }
for f in fixture_handler.pl sleep_handler.pl; do
  [[ ! -e "$PROJ/.zcode/hooks/hook-dispatch/$f" ]] || { echo "FAIL stale test fixture not removed: $f"; fails=$((fails+1)); }
done
[[ -f "$PROJ/.zcode/hooks/hook-dispatch/local-extension.pl" ]] || { echo "FAIL unrelated local extension was removed"; fails=$((fails+1)); }

# --- 2. generated command: ${ZCODE_PROJECT_DIR} form, OS-appropriate, no bare PATH ---
cmd=$(jget "$PROJ/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.command)
[[ "$cmd" == "$EXPECTED_COMMAND" ]] || { echo "FAIL command form: '$cmd' (want '$EXPECTED_COMMAND')"; fails=$((fails+1)); }
[[ "$cmd" == '${ZCODE_PROJECT_DIR}/'* ]] || { echo "FAIL command lacks project template variable"; fails=$((fails+1)); }
case "$cmd" in
  manifest-hook-dispatch*) echo "FAIL bare PATH command emitted"; fails=$((fails+1));;
esac

# --- 3. idempotent re-sync: content unchanged, report converges to "unchanged" ---
pl_md5_before=$(md5_raw "$PROJ/.zcode/hooks/manifest-hook-dispatch.pl")
cfg_before=$(md5_raw "$PROJ/.zcode/config.json")
out=$(run "$PROJ") || { echo "FAIL resync exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"unchanged":\["session/project_context","write_guard/manifest_config_write_guard"\]' \
  || { echo "FAIL resync not reported unchanged"; fails=$((fails+1)); }
pl_md5_after=$(md5_raw "$PROJ/.zcode/hooks/manifest-hook-dispatch.pl")
cfg_after=$(md5_raw "$PROJ/.zcode/config.json")
[[ "$pl_md5_before" == "$pl_md5_after" ]] || { echo "FAIL resync rewrote dispatcher"; fails=$((fails+1)); }
[[ "$cfg_before" == "$cfg_after" ]] || { echo "FAIL resync rewrote config"; fails=$((fails+1)); }

# --- 4. update: a changed source dispatcher propagates, then converges ---
# Append a harmless trailing comment to the deployed .pl in place; a subsequent
# sync must restore it from the source (proof the update path rewrites differs).
printf '\n# deploy-test marker\n' >>"$PROJ/.zcode/hooks/manifest-hook-dispatch.pl"
out=$(run "$PROJ") || { echo "FAIL update exit"; fails=$((fails+1)); }
src_md5=$(md5_lf "$ROOT/scripts/manifest-hook-dispatch.pl")
upd_md5=$(md5_lf "$PROJ/.zcode/hooks/manifest-hook-dispatch.pl")
[[ "$src_md5" == "$upd_md5" ]] || { echo "FAIL update did not restore dispatcher"; fails=$((fails+1)); }
run "$PROJ" >/dev/null || { echo "FAIL post-update resync exit"; fails=$((fails+1)); }

# --- 4b. deployed Perl artifacts are LF-terminated (Linux shebang must work) ---
# The Unix entry point is executed directly via its shebang; a CRLF there makes
# the kernel pass "perl\r" to /usr/bin/env and the launch fails with rc=127.
has_crlf "$PROJ/.zcode/hooks/manifest-hook-dispatch" && { echo "FAIL unix entry has CRLF"; fails=$((fails+1)); }
has_crlf "$PROJ/.zcode/hooks/manifest-hook-dispatch.pl" && { echo "FAIL dispatcher .pl has CRLF"; fails=$((fails+1)); }
# The Windows wrapper is a batch file and MUST keep CRLF.
has_crlf "$PROJ/.zcode/hooks/manifest-hook-dispatch.cmd" || { echo "FAIL .cmd wrapper lacks CRLF"; fails=$((fails+1)); }
# The wrapper must invoke the deployed Perl dispatcher by its %~dp0-relative path.
grep -q 'manifest-hook-dispatch\.pl' "$PROJ/.zcode/hooks/manifest-hook-dispatch.cmd" \
  || { echo "FAIL .cmd wrapper does not reference the dispatcher .pl"; fails=$((fails+1)); }
# On Windows the wrapper must not depend on a bare `perl` on PATH: it records a
# resolved interpreter (an absolute path) or, failing that, still names perl.
if [[ "$HOST_OS" == windows ]]; then
  grep -qiE 'perl(\.exe)?"' "$PROJ/.zcode/hooks/manifest-hook-dispatch.cmd" \
    || { echo "FAIL .cmd wrapper does not select a perl interpreter"; fails=$((fails+1)); }
fi

# --- 5. ownership: project-local dispatcher entries (both OS forms) recognized ---
# Seed a config whose Manifest entries use the project-local .cmd and unix forms
# plus a foreign entry; sync must drop the owned ones and preserve the foreign.
mkdir -p "$TMP/own/.manifest"
write_manifest "$TMP/own"
mkdir -p "$TMP/own/.zcode"
cat >"$TMP/own/.zcode/config.json" <<'JSON'
{
  "hooks": {
    "enabled": true,
    "events": {
      "SessionEnd": [ { "hooks": [ { "type": "process", "command": "foreign-tool", "args": [] } ] } ],
      "SessionStart": [ { "hooks": [
        { "type": "process", "command": "${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch", "args": ["session/project_context"], "enabled": true }
      ] } ],
      "PreToolUse": [ { "hooks": [
        { "type": "process", "command": "${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd", "args": ["session/legacy"], "enabled": true }
      ] } ],
      "UserPromptSubmit": [ { "hooks": [
        { "type": "process", "command": "C:\\proj\\.zcode\\hooks\\manifest-hook-dispatch.cmd", "args": ["session/backslash_cmd"], "enabled": true },
        { "type": "process", "command": "C:\\proj\\.zcode\\hooks\\manifest-hook-dispatch.pl", "args": ["session/backslash_pl"], "enabled": true }
      ] } ]
    }
  }
}
JSON
out=$(run "$TMP/own") || { echo "FAIL own exit"; fails=$((fails+1)); }
# Both project-local forms recognized as owned (legacy dropped, project_context kept).
echo "$out" | grep -q '"removed":\["session/backslash_cmd","session/backslash_pl","session/legacy"\]' \
  || { echo "FAIL Windows backslash paths not recognized/removed: [$out]"; fails=$((fails+1)); }
echo "$out" | grep -q '"unchanged":\["session/project_context"\]' || { echo "FAIL own project_context not recognized as owned"; fails=$((fails+1)); }
[[ "$(jget "$TMP/own/.zcode/config.json" hooks.events.SessionEnd.0.hooks.0.command)" == "foreign-tool" ]] \
  || { echo "FAIL own foreign entry lost"; fails=$((fails+1)); }
# The recognized entry was normalized to the host-OS command form.
[[ "$(jget "$TMP/own/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.command)" == "$EXPECTED_COMMAND" ]] \
  || { echo "FAIL own command not normalized"; fails=$((fails+1)); }

# --- 6. launch from the deployed location (spaces + non-standard characters) ---
EV_SESSION='{"hook_event_name":"SessionStart","session_id":"s1"}'
EV_SAFE='{"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/proj/src/main.c"}}'
EV_PROTECTED='{"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/proj/.manifest/manifest.yaml"}}'

# Run the deployed entry point the same way ZCode's process runner does: the
# program path is passed as a single argument, the event arrives on stdin.
launch_entry(){   # ENTRY HOOKID EVENT_JSON -> stdout in LAUNCH_OUT, rc in LAUNCH_RC
  local entry="$1" id="$2" ev="$3"
  LAUNCH_OUT=$(printf '%s' "$ev" | "$entry" "$id" 60000 2>/dev/null)
  LAUNCH_RC=$?
}

if [[ "$HOST_OS" == unix ]]; then
  ENTRY="$PROJ/.zcode/hooks/manifest-hook-dispatch"
  # 6a. SessionStart -> allow (exit 0), handler output passed through.
  launch_entry "$ENTRY" session/project_context "$EV_SESSION" || true
  [[ $LAUNCH_RC -eq 0 ]] || { echo "FAIL unix launch SessionStart rc=$LAUNCH_RC"; fails=$((fails+1)); }
  [[ -n "$LAUNCH_OUT" ]] || { echo "FAIL unix launch SessionStart empty output"; fails=$((fails+1)); }
  # 6b. PreToolUse safe -> allow (exit 0, empty stdout).
  launch_entry "$ENTRY" write_guard/manifest_config_write_guard "$EV_SAFE" || true
  [[ $LAUNCH_RC -eq 0 ]] || { echo "FAIL unix launch safe rc=$LAUNCH_RC"; fails=$((fails+1)); }
  [[ -z "$LAUNCH_OUT" ]] || { echo "FAIL unix launch safe stdout not empty"; fails=$((fails+1)); }
  # 6c. PreToolUse protected -> structured deny (exit 0 + deny JSON).
  launch_entry "$ENTRY" write_guard/manifest_config_write_guard "$EV_PROTECTED" || true
  [[ $LAUNCH_RC -eq 0 ]] || { echo "FAIL unix launch protected rc=$LAUNCH_RC (want 0)"; fails=$((fails+1)); }
  [[ "$LAUNCH_OUT" == *'"permissionDecision":"deny"'* ]] || { echo "FAIL unix launch deny JSON missing"; fails=$((fails+1)); }
  [[ "$LAUNCH_OUT" == *'"permissionDecisionReason"'* ]] || { echo "FAIL unix launch deny reason missing"; fails=$((fails+1)); }
else
  # Windows: the entry point is the .cmd wrapper. Windows has no shebang, so
  # ZCode launches a process hook through cmd.exe. The event is delivered to the
  # wrapper's stdin through the native process API (Start-Process
  # -RedirectStandardInput), which feeds the child faithfully on every host —
  # unlike a PowerShell `Get-Content | & cmd` pipeline, which delivers no stdin
  # when the child closes it early. The wrapper is launched with a minimal PATH
  # that excludes any Perl directory, so it is proven independent of `perl`
  # being on the launching shell's PATH (the exact condition that broke the
  # GitHub windows-latest runner).
  ENTRY="$PROJ/.zcode/hooks/manifest-hook-dispatch.cmd"
  winpath(){ command -v cygpath >/dev/null 2>&1 && cygpath -w "$1" || printf '%s' "$1"; }
  WENTRY=$(winpath "$ENTRY")
  launch_cmd(){   # HOOKID EVENT_JSON
    local id="$1" ev="$2" evf wevf outf woutf
    evf=$(mktemp); outf=$(mktemp)
    printf '%s' "$ev" >"$evf"
    wevf=$(winpath "$evf"); woutf=$(winpath "$outf")
    LAUNCH_RC=$(pwsh -NoProfile -Command "
      \$env:PATH='C:\Windows\system32;C:\Windows';
      \$a=@('/c','\"$WENTRY\"','$id','60000');
      \$p=Start-Process -FilePath 'cmd.exe' -ArgumentList \$a \
        -RedirectStandardInput '$wevf' -RedirectStandardOutput '$woutf' \
        -NoNewWindow -Wait -PassThru;
      \$p.ExitCode" 2>/dev/null | tr -d '\r')
    LAUNCH_OUT=$(tr -d '\r' <"$outf" 2>/dev/null)
    rm -f "$evf" "$outf"
  }
  launch_cmd session/project_context "$EV_SESSION" || true
  [[ $LAUNCH_RC -eq 0 ]] || { echo "FAIL win launch SessionStart rc=$LAUNCH_RC out=[$LAUNCH_OUT]"; fails=$((fails+1)); }
  [[ "$LAUNCH_OUT" == *"Manifest project"* ]] || { echo "FAIL win launch SessionStart unexpected output: [$LAUNCH_OUT]"; fails=$((fails+1)); }
  launch_cmd write_guard/manifest_config_write_guard "$EV_PROTECTED" || true
  [[ $LAUNCH_RC -eq 0 ]] || { echo "FAIL win launch protected rc=$LAUNCH_RC (want 0) out=[$LAUNCH_OUT]"; fails=$((fails+1)); }
  [[ "$LAUNCH_OUT" == *'"permissionDecision":"deny"'* ]] || { echo "FAIL win launch deny JSON missing: [$LAUNCH_OUT]"; fails=$((fails+1)); }
  [[ "$LAUNCH_OUT" == *'"permissionDecisionReason"'* ]] || { echo "FAIL win launch deny reason missing: [$LAUNCH_OUT]"; fails=$((fails+1)); }
fi

# --- 7. no machine-dependent absolute path in the generated command ---
# The command must be project-relative via the template variable, never a
# hardcoded host path.
case "$EXPECTED_COMMAND" in
  /*|[A-Za-z]:*) echo "FAIL expected command looks machine-dependent"; fails=$((fails+1));;
esac
if grep -q "$TMP" "$PROJ/.zcode/config.json" 2>/dev/null; then
  echo "FAIL generated config contains a machine-dependent path"; fails=$((fails+1))
fi

# --- 8. unreadable handler source must abort deployment (Unix, non-root) ---
# Run a disposable copy of the skill runtime so the permission test never
# changes repository files. Root can read mode-000 files, so skip that case.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) SKIP_UNREADABLE_TEST=1 ;;
  *) if [[ "$(id -u)" -eq 0 ]]; then SKIP_UNREADABLE_TEST=1; else SKIP_UNREADABLE_TEST=0; fi ;;
esac
if [[ "$SKIP_UNREADABLE_TEST" -eq 0 ]]; then
  UNREADABLE_SKILL="$TMP/unreadable-skill-scripts"
  UNREADABLE_PROJECT="$TMP/unreadable-project"
  cp -R "$ROOT/scripts" "$UNREADABLE_SKILL"
  mkdir -p "$UNREADABLE_PROJECT/.manifest"
  write_manifest "$UNREADABLE_PROJECT"
  chmod 000 "$UNREADABLE_SKILL/hook-dispatch/project_context.pl"
  unreadable_out=$(perl "$UNREADABLE_SKILL/hook-sync.pl" \
    "$UNREADABLE_PROJECT/.manifest/manifest.yaml" \
    "$UNREADABLE_PROJECT/.zcode/config.json" 2>&1) && unreadable_rc=0 || unreadable_rc=$?
  chmod 600 "$UNREADABLE_SKILL/hook-dispatch/project_context.pl"
  [[ $unreadable_rc -ne 0 ]] || { echo "FAIL unreadable handler source did not abort"; fails=$((fails+1)); }
  echo "$unreadable_out" | grep -q 'DEPLOY_FAILED: cannot deploy approved handlers' \
    || { echo "FAIL unreadable handler source did not report deployment failure: [$unreadable_out]"; fails=$((fails+1)); }
  [[ ! -f "$UNREADABLE_PROJECT/.zcode/config.json" ]] \
    || { echo "FAIL config written after incomplete handler deployment"; fails=$((fails+1)); }
fi

if [[ $fails -eq 0 ]]; then echo "OK: all hook-deploy tests passed"; else echo "FAILED: $fails test(s) failed"; exit 1; fi
