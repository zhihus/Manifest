#!/usr/bin/env bash
# test-hook-protocol.sh — FR 3.1: protocol-level fixtures for blocking
# PreToolUse handlers. Verifies the *contract representation* in the
# generated .zcode/config.json and in the protocol fixtures, without a real
# ZCode runtime. Contract source: https://zcode.z.ai/en/docs/hooks
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); SYNC=$ROOT/scripts/hook-sync.pl
FIX=$ROOT/tests/fixtures/hook-protocol
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0
run(){ perl "$SYNC" "$1/.manifest/manifest.yaml" "$1/.zcode/config.json"; }

# jget FILE PATH — print the value at dotted PATH (hash keys / array indices):
# scalars raw (strings unquoted, booleans as true/false), objects/arrays as
# canonical JSON. Exits 2 when PATH does not exist.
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
  } elsif (JSON::PP::is_bool($v)) {
    print $v ? "true" : "false", "\n";
  } else {
    print $v, "\n";
  }
' "$1" "$2"; }

# jcanon FILE — print the canonical JSON of the file's top-level value.
jcanon(){ perl -MJSON::PP -e '
  my ($file) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d;
  print JSON::PP->new->canonical(1)->utf8(0)->encode($d), "\n";
' "$1"; }

# jentry FILE HOOKID — print the canonical JSON of the hooks.events entry whose
# manifestHookId == HOOKID. Exits 2 when not found.
jentry(){ perl -MJSON::PP -e '
  my ($file, $id) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d;
  my $ev = (ref($d) eq "HASH" && ref($d->{hooks}) eq "HASH" && ref($d->{hooks}{events}) eq "ARRAY") ? $d->{hooks}{events} : [];
  for my $e (@$ev) {
    next unless ref($e) eq "HASH";
    if (defined $e->{manifestHookId} && $e->{manifestHookId} eq $id) {
      print JSON::PP->new->canonical(1)->utf8(0)->encode($e), "\n";
      exit 0;
    }
  }
  exit 2;
' "$1" "$2"; }

# jidx FILE HOOKID — print the array index of the hooks.events entry whose
# manifestHookId == HOOKID. Exits 2 when not found.
jidx(){ perl -MJSON::PP -e '
  my ($file, $id) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d;
  my $ev = (ref($d) eq "HASH" && ref($d->{hooks}) eq "HASH" && ref($d->{hooks}{events}) eq "ARRAY") ? $d->{hooks}{events} : [];
  for my $i (0 .. $#$ev) {
    my $e = $ev->[$i];
    next unless ref($e) eq "HASH";
    if (defined $e->{manifestHookId} && $e->{manifestHookId} eq $id) { print $i, "\n"; exit 0; }
  }
  exit 2;
' "$1" "$2"; }

# --- 1. blocking PreToolUse entry: generated config matches the fixture ---
mkdir -p "$TMP/blocking/.manifest"
cat >"$TMP/blocking/.manifest/manifest.yaml" <<'YAML'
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
          on_error: deny
          depends_on: [project_context]
YAML
out=$(run "$TMP/blocking") || { echo "FAIL blocking exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"status":"ok"' || { echo "FAIL blocking status"; fails=$((fails+1)); }
[[ -f "$TMP/blocking/.zcode/config.json" ]] || { echo "FAIL blocking config not created"; fails=$((fails+1)); }
gen_entry=$(jentry "$TMP/blocking/.zcode/config.json" "write_guard/manifest_config_write_guard") || { echo "FAIL blocking entry not found"; fails=$((fails+1)); }
want_entry=$(jcanon "$FIX/blocking-entry.json") || { echo "FAIL blocking fixture unreadable"; fails=$((fails+1)); }
[[ "$gen_entry" == "$want_entry" ]] || { echo "FAIL blocking entry mismatch"; echo "  got:  $gen_entry"; echo "  want: $want_entry"; fails=$((fails+1)); }
idx=$(jidx "$TMP/blocking/.zcode/config.json" "write_guard/manifest_config_write_guard") || { echo "FAIL blocking idx"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.onError")" == "deny" ]] || { echo "FAIL blocking onError"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.manifestOwner")" == "manifest" ]] || { echo "FAIL blocking owner"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.manifestHookId")" == "write_guard/manifest_config_write_guard" ]] || { echo "FAIL blocking id"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.command")" == "manifest-hook-dispatch write_guard/manifest_config_write_guard" ]] || { echo "FAIL blocking command"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.runner")" == "process" ]] || { echo "FAIL blocking runner"; fails=$((fails+1)); }
[[ "$(jget "$TMP/blocking/.zcode/config.json" "hooks.events.$idx.event")" == "PreToolUse" ]] || { echo "FAIL blocking event"; fails=$((fails+1)); }

# --- 2. each protocol fixture is well-formed JSON with documented fields ---
# 2a. deny-output: explicit deny protocol shape
[[ "$(jget "$FIX/deny-output.json" contract)" =~ "deny" ]] || { echo "FAIL deny contract"; fails=$((fails+1)); }
[[ "$(jget "$FIX/deny-output.json" source)" == "https://zcode.z.ai/en/docs/hooks" ]] || { echo "FAIL deny source"; fails=$((fails+1)); }
[[ "$(jget "$FIX/deny-output.json" shape.hookSpecificOutput.hookEventName)" == "PreToolUse" ]] || { echo "FAIL deny hookEventName"; fails=$((fails+1)); }
[[ "$(jget "$FIX/deny-output.json" shape.hookSpecificOutput.permissionDecision)" == "deny" ]] || { echo "FAIL deny decision"; fails=$((fails+1)); }
[[ -n "$(jget "$FIX/deny-output.json" shape.hookSpecificOutput.permissionDecisionReason)" ]] || { echo "FAIL deny reason missing"; fails=$((fails+1)); }
[[ "$(jget "$FIX/deny-output.json" exit_code)" == "2" ]] || { echo "FAIL deny exit_code"; fails=$((fails+1)); }
[[ "$(jget "$FIX/deny-output.json" precedence)" == "deny > ask > allow" ]] || { echo "FAIL deny precedence"; fails=$((fails+1)); }

# 2b. timeout: default and both onError outcomes
[[ "$(jget "$FIX/timeout.json" default_timeout_ms)" == "60000" ]] || { echo "FAIL timeout default"; fails=$((fails+1)); }
[[ "$(jget "$FIX/timeout.json" source)" == "https://zcode.z.ai/en/docs/hooks" ]] || { echo "FAIL timeout source"; fails=$((fails+1)); }
[[ "$(jget "$FIX/timeout.json" on_timeout.onError_deny)" =~ "exit code 2" ]] || { echo "FAIL timeout deny"; fails=$((fails+1)); }
[[ "$(jget "$FIX/timeout.json" on_timeout.onError_allow)" =~ "proceed" ]] || { echo "FAIL timeout allow"; fails=$((fails+1)); }

# 2c. malformed-output: documented rules
[[ "$(jget "$FIX/malformed-output.json" source)" == "https://zcode.z.ai/en/docs/hooks" ]] || { echo "FAIL malformed source"; fails=$((fails+1)); }
[[ "$(jget "$FIX/malformed-output.json" rules.non_json)" =~ "never enters the model context" ]] || { echo "FAIL malformed non_json"; fails=$((fails+1)); }
[[ "$(jget "$FIX/malformed-output.json" rules.parsed)" =~ "starts with" ]] || { echo "FAIL malformed parsed"; fails=$((fails+1)); }
[[ "$(jget "$FIX/malformed-output.json" rules.unknown_fields)" =~ "ignored" ]] || { echo "FAIL malformed unknown"; fails=$((fails+1)); }
[[ "$(jget "$FIX/malformed-output.json" rules.wrong_type_or_mismatched_event)" =~ "failed" ]] || { echo "FAIL malformed wrong type"; fails=$((fails+1)); }

# --- 3. all fixtures parse as valid JSON (JSON::PP round-trip) ---
for f in blocking-entry deny-output timeout malformed-output; do
  jcanon "$FIX/$f.json" >/dev/null 2>&1 || { echo "FAIL $f not valid JSON"; fails=$((fails+1)); }
done

if [[ $fails -gt 0 ]]; then echo "test-hook-protocol: $fails failure(s)"; exit 1; fi
echo "test-hook-protocol: all checks passed"