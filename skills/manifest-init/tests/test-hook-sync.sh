#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); SYNC=$ROOT/scripts/hook-sync.pl
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0
run(){ perl "$SYNC" "$1/.manifest/manifest.yaml" "$1/.zcode/config.json"; }

# jget FILE PATH — print the value at dotted PATH (hash keys / array
# indices): scalars raw (strings unquoted, booleans as true/false),
# objects/arrays as canonical JSON. Exits 2 when PATH does not exist.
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

# --- 1. happy path: no existing config.json -> created with Manifest
# ---    entries, hooks.enabled true, ownership markers present ---
mkdir -p "$TMP/happy/.manifest"
cat >"$TMP/happy/.manifest/manifest.yaml" <<'YAML'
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
        task_exists:
          enabled: true
          event: PreToolUse
          on_error: deny
          depends_on: [project_context]
YAML
out=$(run "$TMP/happy") || { echo "FAIL happy exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"status":"ok"' || { echo "FAIL happy status"; fails=$((fails+1)); }
[[ -f "$TMP/happy/.zcode/config.json" ]] || { echo "FAIL happy config not created"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.enabled)" == "true" ]] || { echo "FAIL happy enabled not true"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.0.manifestHookId)" == "session/project_context" ]] || { echo "FAIL happy entry0 id"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.0.manifestOwner)" == "manifest" ]] || { echo "FAIL happy entry0 owner"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.0.command)" == "manifest-hook-dispatch session/project_context" ]] || { echo "FAIL happy entry0 command"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.1.manifestHookId)" == "write_guard/task_exists" ]] || { echo "FAIL happy entry1 id"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.1.onError)" == "deny" ]] || { echo "FAIL happy entry1 onError"; fails=$((fails+1)); }
echo "$out" | grep -q '"added":\["session/project_context","write_guard/task_exists"\]' || { echo "FAIL happy added"; fails=$((fails+1)); }
echo "$out" | grep -q '"global_switch":"true"' || { echo "FAIL happy global_switch"; fails=$((fails+1)); }

# --- 2. foreign hook + unrelated top-level property preserved ---
mkdir -p "$TMP/foreign/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/foreign/.manifest/manifest.yaml"
mkdir -p "$TMP/foreign/.zcode"
cat >"$TMP/foreign/.zcode/config.json" <<'JSON'
{
  "theme": "dark",
  "hooks": {
    "events": [
      { "event": "SessionEnd", "runner": "process", "command": "my-custom-script" }
    ]
  }
}
JSON
before_foreign=$(jget "$TMP/foreign/.zcode/config.json" hooks.events.0)
out=$(run "$TMP/foreign") || { echo "FAIL foreign exit"; fails=$((fails+1)); }
after_foreign=$(jget "$TMP/foreign/.zcode/config.json" hooks.events.0)
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL foreign entry changed"; fails=$((fails+1)); }
[[ "$(jget "$TMP/foreign/.zcode/config.json" theme)" == "dark" ]] || { echo "FAIL theme property lost"; fails=$((fails+1)); }
[[ "$(jget "$TMP/foreign/.zcode/config.json" hooks.events.1.manifestHookId)" == "session/project_context" ]] || { echo "FAIL foreign manifest entry not added"; fails=$((fails+1)); }
echo "$out" | grep -q '"added":\["session/project_context","write_guard/task_exists"\]' || { echo "FAIL foreign added"; fails=$((fails+1)); }

# --- 3. idempotence: second run produces a byte-identical config.json ---
mkdir -p "$TMP/idem/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/idem/.manifest/manifest.yaml"
run "$TMP/idem" >"$TMP/idem1.out"
h1=$(sha256sum "$TMP/idem/.zcode/config.json" | awk '{print $1}')
run "$TMP/idem" >"$TMP/idem2.out"
h2=$(sha256sum "$TMP/idem/.zcode/config.json" | awk '{print $1}')
[[ "$h1" == "$h2" ]] || { echo "FAIL idempotence bytes differ"; fails=$((fails+1)); }
grep -q '"added":\[\]' "$TMP/idem2.out" || { echo "FAIL idempotence second run added not empty"; fails=$((fails+1)); }
grep -q '"unchanged":\["session/project_context","write_guard/task_exists"\]' "$TMP/idem2.out" || { echo "FAIL idempotence unchanged"; fails=$((fails+1)); }

# --- 4. global switch hooks.enabled: false is preserved + warned ---
mkdir -p "$TMP/gswitch/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/gswitch/.manifest/manifest.yaml"
mkdir -p "$TMP/gswitch/.zcode"
cat >"$TMP/gswitch/.zcode/config.json" <<'JSON'
{ "hooks": { "enabled": false, "events": [] } }
JSON
out=$(run "$TMP/gswitch") || { echo "FAIL gswitch exit"; fails=$((fails+1)); }
[[ "$(jget "$TMP/gswitch/.zcode/config.json" hooks.enabled)" == "false" ]] || { echo "FAIL gswitch enabled changed"; fails=$((fails+1)); }
echo "$out" | grep -q '"global_switch":"false"' || { echo "FAIL gswitch report state"; fails=$((fails+1)); }
echo "$out" | grep -q 'global switch hooks.enabled is false' || { echo "FAIL gswitch warning"; fails=$((fails+1)); }

# --- 5. disabling a hook removes its Manifest-owned entry, foreign kept ---
mkdir -p "$TMP/remove/.manifest"
cat >"$TMP/remove/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: true
          event: SessionStart
          depends_on: []
        legacy_hook:
          enabled: true
          event: PreToolUse
          depends_on: []
YAML
mkdir -p "$TMP/remove/.zcode"
cat >"$TMP/remove/.zcode/config.json" <<'JSON'
{
  "hooks": {
    "enabled": true,
    "events": [
      { "event": "SessionEnd", "runner": "process", "command": "my-custom-script" },
      { "event": "SessionStart", "runner": "process", "command": "manifest-hook-dispatch session/project_context", "manifestOwner": "manifest", "manifestHookId": "session/project_context" },
      { "event": "PreToolUse", "runner": "process", "command": "manifest-hook-dispatch session/legacy_hook", "manifestOwner": "manifest", "manifestHookId": "session/legacy_hook" }
    ]
  }
}
JSON
before_foreign=$(jget "$TMP/remove/.zcode/config.json" hooks.events.0)
# disable legacy_hook in the manifest and re-sync
cat >"$TMP/remove/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: true
          event: SessionStart
          depends_on: []
        legacy_hook:
          enabled: false
          event: PreToolUse
          depends_on: []
YAML
out=$(run "$TMP/remove") || { echo "FAIL remove exit"; fails=$((fails+1)); }
after_foreign=$(jget "$TMP/remove/.zcode/config.json" hooks.events.0)
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL remove foreign changed"; fails=$((fails+1)); }
[[ "$(jget "$TMP/remove/.zcode/config.json" hooks.events.1.manifestHookId)" == "session/project_context" ]] || { echo "FAIL remove kept entry"; fails=$((fails+1)); }
if jget "$TMP/remove/.zcode/config.json" hooks.events.2.manifestHookId >/dev/null 2>&1; then
  echo "FAIL remove stale entry still present"; fails=$((fails+1));
fi
echo "$out" | grep -q '"removed":\["session/legacy_hook"\]' || { echo "FAIL remove report removed"; fails=$((fails+1)); }
echo "$out" | grep -q '"unchanged":\["session/project_context"\]' || { echo "FAIL remove report unchanged"; fails=$((fails+1)); }

# --- 6. malformed config.json -> abort, no write ---
mkdir -p "$TMP/badjson/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/badjson/.manifest/manifest.yaml"
mkdir -p "$TMP/badjson/.zcode"
printf '{ "hooks": { "events": [ ' >"$TMP/badjson/.zcode/config.json"
before_bad=$(sha256sum "$TMP/badjson/.zcode/config.json" | awk '{print $1}')
if out=$(run "$TMP/badjson" 2>&1); then echo "FAIL badjson accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q '"status":"aborted"' || { echo "FAIL badjson status"; fails=$((fails+1)); }
  echo "$out" | grep -q 'MALFORMED_JSON' || { echo "FAIL badjson code"; fails=$((fails+1)); }
fi
after_bad=$(sha256sum "$TMP/badjson/.zcode/config.json" | awk '{print $1}')
[[ "$before_bad" == "$after_bad" ]] || { echo "FAIL badjson file changed"; fails=$((fails+1)); }

# --- 7. manifest without hooks: section -> no Manifest hooks, foreign kept ---
mkdir -p "$TMP/nohooks/.manifest"
cat >"$TMP/nohooks/.manifest/manifest.yaml" <<'YAML'
project:
  name: demo
components:
  todoing:
    enabled: true
YAML
mkdir -p "$TMP/nohooks/.zcode"
cat >"$TMP/nohooks/.zcode/config.json" <<'JSON'
{
  "theme": "light",
  "hooks": {
    "events": [
      { "event": "SessionEnd", "runner": "process", "command": "my-custom-script" }
    ]
  }
}
JSON
before_foreign=$(jget "$TMP/nohooks/.zcode/config.json" hooks.events.0)
out=$(run "$TMP/nohooks") || { echo "FAIL nohooks exit"; fails=$((fails+1)); }
after_foreign=$(jget "$TMP/nohooks/.zcode/config.json" hooks.events.0)
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL nohooks foreign changed"; fails=$((fails+1)); }
[[ "$(jget "$TMP/nohooks/.zcode/config.json" theme)" == "light" ]] || { echo "FAIL nohooks theme lost"; fails=$((fails+1)); }
if jget "$TMP/nohooks/.zcode/config.json" hooks.events.1.manifestHookId >/dev/null 2>&1; then
  echo "FAIL nohooks manifest entry written"; fails=$((fails+1));
fi
echo "$out" | grep -q '"added":\[\]' || { echo "FAIL nohooks added not empty"; fails=$((fails+1)); }
echo "$out" | grep -q '"global_switch":"absent"' || { echo "FAIL nohooks global_switch"; fails=$((fails+1)); }

# --- 8. invalid graph (cycle) -> abort, no write ---
mkdir -p "$TMP/cycle/.manifest"
cat >"$TMP/cycle/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: [h2]
        h2:
          enabled: true
          event: PreToolUse
          depends_on: [h1]
YAML
if out=$(run "$TMP/cycle" 2>&1); then echo "FAIL cycle accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q '"status":"aborted"' || { echo "FAIL cycle status"; fails=$((fails+1)); }
  echo "$out" | grep -q 'CYCLE' || { echo "FAIL cycle code"; fails=$((fails+1)); }
fi
[[ ! -e "$TMP/cycle/.zcode/config.json" ]] || { echo "FAIL cycle wrote config"; fails=$((fails+1)); }

if [[ $fails -eq 0 ]]; then echo "OK: all hook-sync tests passed"; else echo "FAILED: $fails test(s) failed"; exit 1; fi