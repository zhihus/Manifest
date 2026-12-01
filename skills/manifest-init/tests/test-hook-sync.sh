#!/usr/bin/env bash
# test-hook-sync.sh — regression suite for the ZCode workspace-hook
# synchronizer (object-valued schema). Covers: happy path, foreign-hook
# preservation, idempotence, global-switch preservation, per-hook and group
# switches, matcher grouping, dependency DAG validation, ownership collisions,
# malformed input, and atomic-write safety.
#
# Schema under test: hooks.events is an object keyed by event name; each value
# is an array of matcher groups; each matcher group is { matcher?, hooks: [...] }.
# A Manifest-owned process runner is identified by command == the dispatcher and
# args carrying the stable hook ID (no custom JSON properties).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); SYNC=$ROOT/scripts/hook-sync.pl
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0

# The generated command references the project-local dispatcher through the
# ZCode template variable ${ZCODE_PROJECT_DIR}. The synchronizer selects the
# entry-point form by host OS (mirroring its $^O / $ENV{OS} detection): the
# .cmd wrapper on Windows, the extension-less Perl entry point elsewhere.
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) EXPECTED_DISPATCHER='${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd' ;;
  *)                    EXPECTED_DISPATCHER='${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch' ;;
esac

# The synchronizer's catalog gate (fix #5) rejects any effective hook ID that
# is not in the approved handler catalog. The production catalog
# (hook-catalog.json) contains only real handlers; the test fixture hook IDs
# used below are registered through the MANIFEST_HOOK_CATALOG extension so the
# gate accepts them. The handler name is irrelevant to the synchronizer (it
# only checks ID presence), so a shared fixture name is used throughout.
cat >"$TMP/catalog.json" <<'JSON'
{
  "session/legacy_hook": { "handler": "fixture_handler.pl", "contract": "allow" },
  "a/h1": { "handler": "fixture_handler.pl", "contract": "allow" },
  "a/h2": { "handler": "fixture_handler.pl", "contract": "allow" },
  "a/base": { "handler": "fixture_handler.pl", "contract": "allow" },
  "a/dependent": { "handler": "fixture_handler.pl", "contract": "allow" },
  "session/base": { "handler": "fixture_handler.pl", "contract": "allow" },
  "guard/dependent": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/hook_write": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/hook_edit": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/hook_nomatch": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/keep": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/drop": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/h1": { "handler": "fixture_handler.pl", "contract": "allow" }
}
JSON
export MANIFEST_TEST_MODE=1
export MANIFEST_HOOK_CATALOG="$TMP/catalog.json"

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

# jcanon FILE — print the canonical JSON of the file's top-level value.
jcanon(){ perl -MJSON::PP -e '
  my ($file) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d;
  print JSON::PP->new->canonical(1)->utf8(0)->encode($d), "\n";
' "$1"; }

# jrunner FILE HOOKID — print the canonical JSON of the process runner whose
# args carry HOOKID. Exits 2 when not found.
jrunner(){ perl -MJSON::PP -e '
  my ($file, $id) = @ARGV;
  open(my $fh, "<", $file) or exit 2;
  local $/; my $t = <$fh>; close $fh;
  my $d = eval { JSON::PP->new->utf8(0)->decode($t) };
  exit 2 unless defined $d && ref($d) eq "HASH";
  my $ev = (ref($d->{hooks}) eq "HASH" && ref($d->{hooks}{events}) eq "HASH") ? $d->{hooks}{events} : {};
  for my $groups (values %$ev) {
    next unless ref($groups) eq "ARRAY";
    for my $g (@$groups) {
      next unless ref($g) eq "HASH" && ref($g->{hooks}) eq "ARRAY";
      for my $h (@{$g->{hooks}}) {
        next unless ref($h) eq "HASH";
        if (ref($h->{args}) eq "ARRAY" && grep({ $_ eq $id } @{$h->{args}})) {
          print JSON::PP->new->canonical(1)->utf8(0)->encode($h), "\n";
          exit 0;
        }
      }
    }
  }
  exit 2;
' "$1" "$2"; }

# has_runner FILE HOOKID — exit 0 if a runner with args==HOOKID exists, else 1.
has_runner(){ jrunner "$1" "$2" >/dev/null 2>&1; }

# --- 1. happy path: no existing config -> object-valued schema, enabled true ---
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
        manifest_config_write_guard:
          enabled: true
          event: PreToolUse
          matcher: "Write|Edit"
          on_error: deny
          depends_on: [project_context]
YAML
out=$(run "$TMP/happy") || { echo "FAIL happy exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"status":"ok"' || { echo "FAIL happy status"; fails=$((fails+1)); }
[[ -f "$TMP/happy/.zcode/config.json" ]] || { echo "FAIL happy config not created"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.enabled)" == "true" ]] || { echo "FAIL happy enabled not true"; fails=$((fails+1)); }
# events is an object keyed by event name
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.command)" == "$EXPECTED_DISPATCHER" ]] || { echo "FAIL happy command"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.args.0)" == "session/project_context" ]] || { echo "FAIL happy hook id arg"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.type)" == "process" ]] || { echo "FAIL happy type"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.PreToolUse.0.matcher)" == "Write|Edit" ]] || { echo "FAIL happy matcher"; fails=$((fails+1)); }
[[ "$(jget "$TMP/happy/.zcode/config.json" hooks.events.PreToolUse.0.hooks.0.onError)" == "deny" ]] || { echo "FAIL happy onError"; fails=$((fails+1)); }
# no custom ownership properties
if jget "$TMP/happy/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.manifestOwner >/dev/null 2>&1; then echo "FAIL happy custom owner"; fails=$((fails+1)); fi
if jget "$TMP/happy/.zcode/config.json" hooks.events.SessionStart.0.hooks.0.manifestHookId >/dev/null 2>&1; then echo "FAIL happy custom id"; fails=$((fails+1)); fi
echo "$out" | grep -q '"added":\["session/project_context","write_guard/manifest_config_write_guard"\]' || { echo "FAIL happy added"; fails=$((fails+1)); }
echo "$out" | grep -q '"global_switch":"true"' || { echo "FAIL happy global_switch"; fails=$((fails+1)); }

# --- 2. foreign hook (object-valued) + unrelated top-level property preserved ---
mkdir -p "$TMP/foreign/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/foreign/.manifest/manifest.yaml"
mkdir -p "$TMP/foreign/.zcode"
cat >"$TMP/foreign/.zcode/config.json" <<'JSON'
{
  "theme": "dark",
  "hooks": {
    "enabled": true,
    "events": {
      "SessionEnd": [
        { "hooks": [ { "type": "process", "command": "my-custom-script", "args": [] } ] }
      ]
    }
  }
}
JSON
before_foreign=$(jcanon "$TMP/foreign/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
out=$(run "$TMP/foreign") || { echo "FAIL foreign exit"; fails=$((fails+1)); }
after_foreign=$(jcanon "$TMP/foreign/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL foreign entry changed"; fails=$((fails+1)); }
[[ "$(jget "$TMP/foreign/.zcode/config.json" theme)" == "dark" ]] || { echo "FAIL theme property lost"; fails=$((fails+1)); }
has_runner "$TMP/foreign/.zcode/config.json" "session/project_context" || { echo "FAIL foreign manifest entry not added"; fails=$((fails+1)); }
echo "$out" | grep -q '"added":\["session/project_context","write_guard/manifest_config_write_guard"\]' || { echo "FAIL foreign added"; fails=$((fails+1)); }

# --- 3. idempotence: second run produces a byte-identical config.json ---
mkdir -p "$TMP/idem/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/idem/.manifest/manifest.yaml"
run "$TMP/idem" >"$TMP/idem1.out"
h1=$(sha256sum "$TMP/idem/.zcode/config.json" | awk '{print $1}')
run "$TMP/idem" >"$TMP/idem2.out"
h2=$(sha256sum "$TMP/idem/.zcode/config.json" | awk '{print $1}')
[[ "$h1" == "$h2" ]] || { echo "FAIL idempotence bytes differ"; fails=$((fails+1)); }
grep -q '"added":\[\]' "$TMP/idem2.out" || { echo "FAIL idempotence second run added not empty"; fails=$((fails+1)); }
grep -q '"unchanged":\["session/project_context","write_guard/manifest_config_write_guard"\]' "$TMP/idem2.out" || { echo "FAIL idempotence unchanged"; fails=$((fails+1)); }

# --- 4. global switch hooks.enabled: false is preserved + warned ---
mkdir -p "$TMP/gswitch/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/gswitch/.manifest/manifest.yaml"
mkdir -p "$TMP/gswitch/.zcode"
printf '%s' '{ "hooks": { "enabled": false, "events": {} } }' >"$TMP/gswitch/.zcode/config.json"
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
    "events": {
      "SessionEnd": [ { "hooks": [ { "type": "process", "command": "my-custom-script", "args": [] } ] } ],
      "SessionStart": [ { "hooks": [ { "type": "process", "command": "manifest-hook-dispatch", "args": ["session/project_context"], "enabled": true } ] } ],
      "PreToolUse": [ { "hooks": [ { "type": "process", "command": "manifest-hook-dispatch", "args": ["session/legacy_hook"], "enabled": true } ] } ]
    }
  }
}
JSON
before_foreign=$(jcanon "$TMP/remove/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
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
after_foreign=$(jcanon "$TMP/remove/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL remove foreign changed"; fails=$((fails+1)); }
has_runner "$TMP/remove/.zcode/config.json" "session/project_context" || { echo "FAIL remove kept entry"; fails=$((fails+1)); }
if has_runner "$TMP/remove/.zcode/config.json" "session/legacy_hook"; then echo "FAIL remove stale entry still present"; fails=$((fails+1)); fi
echo "$out" | grep -q '"removed":\["session/legacy_hook"\]' || { echo "FAIL remove report removed"; fails=$((fails+1)); }
echo "$out" | grep -q '"unchanged":\["session/project_context"\]' || { echo "FAIL remove report unchanged"; fails=$((fails+1)); }

# --- 6. malformed config.json -> abort, no write ---
mkdir -p "$TMP/badjson/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/badjson/.manifest/manifest.yaml"
mkdir -p "$TMP/badjson/.zcode"
printf '{ "hooks": { "events": { ' >"$TMP/badjson/.zcode/config.json"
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
    "enabled": true,
    "events": {
      "SessionEnd": [ { "hooks": [ { "type": "process", "command": "my-custom-script", "args": [] } ] } ]
    }
  }
}
JSON
before_foreign=$(jcanon "$TMP/nohooks/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
out=$(run "$TMP/nohooks") || { echo "FAIL nohooks exit"; fails=$((fails+1)); }
after_foreign=$(jcanon "$TMP/nohooks/.zcode/config.json" | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $d=JSON::PP->new->decode($t); print JSON::PP->new->canonical(1)->encode($d->{hooks}{events}{SessionEnd}),"\n"')
[[ "$before_foreign" == "$after_foreign" ]] || { echo "FAIL nohooks foreign changed"; fails=$((fails+1)); }
[[ "$(jget "$TMP/nohooks/.zcode/config.json" theme)" == "light" ]] || { echo "FAIL nohooks theme lost"; fails=$((fails+1)); }
if has_runner "$TMP/nohooks/.zcode/config.json" "session/project_context"; then echo "FAIL nohooks manifest entry written"; fails=$((fails+1)); fi
echo "$out" | grep -q '"added":\[\]' || { echo "FAIL nohooks added not empty"; fails=$((fails+1)); }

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

# --- 9. dependency validation: unknown id, duplicate id ---
mkdir -p "$TMP/unkdep/.manifest"
cat >"$TMP/unkdep/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: [does_not_exist]
YAML
if out=$(run "$TMP/unkdep" 2>&1); then echo "FAIL unkdep accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'UNKNOWN_DEPENDENCY' || { echo "FAIL unkdep code"; fails=$((fails+1)); }
fi

mkdir -p "$TMP/dupid/.manifest"
cat >"$TMP/dupid/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: []
    b:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PostToolUse
          depends_on: []
YAML
if out=$(run "$TMP/dupid" 2>&1); then echo "FAIL dupid accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'DUPLICATE_ID' || { echo "FAIL dupid code"; fails=$((fails+1)); }
fi

# --- 10. disabled prerequisite -> dependent ineffective (no abort) ---
mkdir -p "$TMP/prereq/.manifest"
cat >"$TMP/prereq/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        base:
          enabled: false
          event: SessionStart
          depends_on: []
        dependent:
          enabled: true
          event: PreToolUse
          depends_on: [base]
YAML
out=$(run "$TMP/prereq") || { echo "FAIL prereq exit"; fails=$((fails+1)); }
if has_runner "$TMP/prereq/.zcode/config.json" "a/dependent"; then echo "FAIL prereq dependent registered despite disabled prereq"; fails=$((fails+1)); fi
if has_runner "$TMP/prereq/.zcode/config.json" "a/base"; then echo "FAIL prereq disabled base registered"; fails=$((fails+1)); fi
echo "$out" | grep -q '"added":\[\]' || { echo "FAIL prereq added not empty"; fails=$((fails+1)); }

# --- 11. cross-group dependency resolves and registers ---
mkdir -p "$TMP/xgroup/.manifest"
cat >"$TMP/xgroup/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: true
      hooks:
        base:
          enabled: true
          event: SessionStart
          depends_on: []
    guard:
      enabled: true
      hooks:
        dependent:
          enabled: true
          event: PreToolUse
          depends_on: [session/base]
YAML
out=$(run "$TMP/xgroup") || { echo "FAIL xgroup exit"; fails=$((fails+1)); }
has_runner "$TMP/xgroup/.zcode/config.json" "guard/dependent" || { echo "FAIL xgroup cross-group dependent not registered"; fails=$((fails+1)); }
has_runner "$TMP/xgroup/.zcode/config.json" "session/base" || { echo "FAIL xgroup base not registered"; fails=$((fails+1)); }

# --- 12. matcher grouping: same event, different matchers -> separate groups ---
mkdir -p "$TMP/matchers/.manifest"
cat >"$TMP/matchers/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    g:
      enabled: true
      hooks:
        hook_write:
          enabled: true
          event: PreToolUse
          matcher: "Write"
          depends_on: []
        hook_edit:
          enabled: true
          event: PreToolUse
          matcher: "Edit"
          depends_on: []
        hook_nomatch:
          enabled: true
          event: PreToolUse
          depends_on: []
YAML
out=$(run "$TMP/matchers") || { echo "FAIL matchers exit"; fails=$((fails+1)); }
# PreToolUse should have three matcher groups: matcher "Write", matcher "Edit", and no matcher.
n_groups=$(jget "$TMP/matchers/.zcode/config.json" hooks.events.PreToolUse | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $a=JSON::PP->new->decode($t); print scalar(@$a),"\n"')
[[ "$n_groups" == "3" ]] || { echo "FAIL matchers expected 3 groups got $n_groups"; fails=$((fails+1)); }
# Sort order: the no-matcher group first, then matchers alphabetically.
if jget "$TMP/matchers/.zcode/config.json" hooks.events.PreToolUse.0.matcher >/dev/null 2>&1; then echo "FAIL matchers group0 must have no matcher"; fails=$((fails+1)); fi
[[ "$(jget "$TMP/matchers/.zcode/config.json" hooks.events.PreToolUse.1.matcher)" == "Edit" ]] || { echo "FAIL matchers group1 matcher"; fails=$((fails+1)); }
[[ "$(jget "$TMP/matchers/.zcode/config.json" hooks.events.PreToolUse.2.matcher)" == "Write" ]] || { echo "FAIL matchers group2 matcher"; fails=$((fails+1)); }

# --- 13. independent switches: disabling one hook leaves others registered ---
mkdir -p "$TMP/indep/.manifest"
cat >"$TMP/indep/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    g:
      enabled: true
      hooks:
        keep:
          enabled: true
          event: SessionStart
          depends_on: []
        drop:
          enabled: false
          event: PostToolUse
          depends_on: []
YAML
out=$(run "$TMP/indep") || { echo "FAIL indep exit"; fails=$((fails+1)); }
has_runner "$TMP/indep/.zcode/config.json" "g/keep" || { echo "FAIL indep keep not registered"; fails=$((fails+1)); }
if has_runner "$TMP/indep/.zcode/config.json" "g/drop"; then echo "FAIL indep drop registered"; fails=$((fails+1)); fi
# the manifest itself is never rewritten by the synchronizer
grep -q 'enabled: false' "$TMP/indep/.manifest/manifest.yaml" || { echo "FAIL indep manifest mutated"; fails=$((fails+1)); }

# --- 14. group disable preserves hook switches; re-enable restores ---
mkdir -p "$TMP/groupoff/.manifest"
cat >"$TMP/groupoff/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    g:
      enabled: false
      hooks:
        h1:
          enabled: true
          event: SessionStart
          depends_on: []
YAML
out=$(run "$TMP/groupoff") || { echo "FAIL groupoff exit"; fails=$((fails+1)); }
if has_runner "$TMP/groupoff/.zcode/config.json" "g/h1"; then echo "FAIL groupoff hook registered despite disabled group"; fails=$((fails+1)); fi
# stored hook switch is still true in the manifest (not mutated)
grep -q 'enabled: true' "$TMP/groupoff/.manifest/manifest.yaml" || { echo "FAIL groupoff hook switch mutated"; fails=$((fails+1)); }
# re-enable the group -> hook comes back
sed -i 's/^      enabled: false$/      enabled: true/' "$TMP/groupoff/.manifest/manifest.yaml"
out=$(run "$TMP/groupoff") || { echo "FAIL groupoff re-enable exit"; fails=$((fails+1)); }
has_runner "$TMP/groupoff/.zcode/config.json" "g/h1" || { echo "FAIL groupoff re-enable hook not restored"; fails=$((fails+1)); }

# --- 15. ownership collision: dispatcher command without a hook ID -> abort ---
mkdir -p "$TMP/collide/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/collide/.manifest/manifest.yaml"
mkdir -p "$TMP/collide/.zcode"
cat >"$TMP/collide/.zcode/config.json" <<'JSON'
{
  "hooks": {
    "enabled": true,
    "events": {
      "PreToolUse": [ { "hooks": [ { "type": "process", "command": "manifest-hook-dispatch", "args": [] } ] } ]
    }
  }
}
JSON
before_collide=$(sha256sum "$TMP/collide/.zcode/config.json" | awk '{print $1}')
if out=$(run "$TMP/collide" 2>&1); then echo "FAIL collide accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'AMBIGUOUS_OWNERSHIP' || { echo "FAIL collide code"; fails=$((fails+1)); }
fi
after_collide=$(sha256sum "$TMP/collide/.zcode/config.json" | awk '{print $1}')
[[ "$before_collide" == "$after_collide" ]] || { echo "FAIL collide file changed"; fails=$((fails+1)); }

# --- 16. duplicate Manifest-owned entry -> abort ---
mkdir -p "$TMP/dupowned/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/dupowned/.manifest/manifest.yaml"
mkdir -p "$TMP/dupowned/.zcode"
cat >"$TMP/dupowned/.zcode/config.json" <<'JSON'
{
  "hooks": {
    "enabled": true,
    "events": {
      "SessionStart": [
        { "hooks": [ { "type": "process", "command": "manifest-hook-dispatch", "args": ["session/project_context"], "enabled": true } ] },
        { "hooks": [ { "type": "process", "command": "manifest-hook-dispatch", "args": ["session/project_context"], "enabled": true } ] }
      ]
    }
  }
}
JSON
before_dup=$(sha256sum "$TMP/dupowned/.zcode/config.json" | awk '{print $1}')
if out=$(run "$TMP/dupowned" 2>&1); then echo "FAIL dupowned accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'AMBIGUOUS_OWNERSHIP' || { echo "FAIL dupowned code"; fails=$((fails+1)); }
fi
after_dup=$(sha256sum "$TMP/dupowned/.zcode/config.json" | awk '{print $1}')
[[ "$before_dup" == "$after_dup" ]] || { echo "FAIL dupowned file changed"; fails=$((fails+1)); }

# --- 17. unsupported structure (hooks.events is an array) -> abort ---
mkdir -p "$TMP/badstruct/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/badstruct/.manifest/manifest.yaml"
mkdir -p "$TMP/badstruct/.zcode"
printf '%s' '{ "hooks": { "events": [ { "event": "X" } ] } }' >"$TMP/badstruct/.zcode/config.json"
before_bs=$(sha256sum "$TMP/badstruct/.zcode/config.json" | awk '{print $1}')
if out=$(run "$TMP/badstruct" 2>&1); then echo "FAIL badstruct accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'UNSUPPORTED_STRUCTURE' || { echo "FAIL badstruct code"; fails=$((fails+1)); }
fi
after_bs=$(sha256sum "$TMP/badstruct/.zcode/config.json" | awk '{print $1}')
[[ "$before_bs" == "$after_bs" ]] || { echo "FAIL badstruct file changed"; fails=$((fails+1)); }

# --- 18. atomic-write failure: target path is a directory -> original intact ---
mkdir -p "$TMP/atomic/.manifest"
cp "$TMP/happy/.manifest/manifest.yaml" "$TMP/atomic/.manifest/manifest.yaml"
mkdir -p "$TMP/atomic/.zcode"
mkdir "$TMP/atomic/.zcode/config.json"   # a DIRECTORY, not a file
if out=$(run "$TMP/atomic" 2>&1); then echo "FAIL atomic accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q '"status":"aborted"' || { echo "FAIL atomic status"; fails=$((fails+1)); }
fi
[[ -d "$TMP/atomic/.zcode/config.json" ]] || { echo "FAIL atomic original (dir) not intact"; fails=$((fails+1)); }

# --- 19. foreign matcher-group order is preserved (fix #9) ---
# Foreign matcher groups keep their ORIGINAL relative order; Manifest-owned
# groups are appended after them, never interleaved or re-sorted.
mkdir -p "$TMP/forder/.manifest"
cat >"$TMP/forder/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    write_guard:
      enabled: true
      hooks:
        manifest_config_write_guard:
          enabled: true
          event: PreToolUse
          matcher: "Write|Edit"
          on_error: deny
          depends_on: []
YAML
mkdir -p "$TMP/forder/.zcode"
cat >"$TMP/forder/.zcode/config.json" <<'JSON'
{
  "hooks": {
    "enabled": true,
    "events": {
      "PreToolUse": [
        { "matcher": "zzz", "hooks": [ { "type": "process", "command": "foreign-zzz", "args": [] } ] },
        { "matcher": "aaa", "hooks": [ { "type": "process", "command": "foreign-aaa", "args": [] } ] }
      ]
    }
  }
}
JSON
out=$(run "$TMP/forder") || { echo "FAIL forder exit"; fails=$((fails+1)); }
# Three matcher groups: the two foreign groups (in original order) plus the
# Manifest group appended last.
n_forder=$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse | perl -MJSON::PP -e 'local $/; my $t=<STDIN>; my $a=JSON::PP->new->decode($t); print scalar(@$a),"\n"')
[[ "$n_forder" == "3" ]] || { echo "FAIL forder expected 3 groups got $n_forder"; fails=$((fails+1)); }
# Foreign order preserved: zzz first, aaa second (NOT re-sorted to aaa,zzz).
[[ "$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse.0.matcher)" == "zzz" ]] || { echo "FAIL forder group0 must be zzz (original order)"; fails=$((fails+1)); }
[[ "$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse.1.matcher)" == "aaa" ]] || { echo "FAIL forder group1 must be aaa (original order)"; fails=$((fails+1)); }
# Manifest group appended last.
[[ "$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse.2.matcher)" == "Write|Edit" ]] || { echo "FAIL forder group2 must be the Manifest group"; fails=$((fails+1)); }
# Foreign runners preserved intact.
[[ "$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse.0.hooks.0.command)" == "foreign-zzz" ]] || { echo "FAIL forder foreign-zzz runner lost"; fails=$((fails+1)); }
[[ "$(jget "$TMP/forder/.zcode/config.json" hooks.events.PreToolUse.1.hooks.0.command)" == "foreign-aaa" ]] || { echo "FAIL forder foreign-aaa runner lost"; fails=$((fails+1)); }
# Manifest runner present in the appended group.
has_runner "$TMP/forder/.zcode/config.json" "write_guard/manifest_config_write_guard" || { echo "FAIL forder manifest runner missing"; fails=$((fails+1)); }

if [[ $fails -eq 0 ]]; then echo "OK: all hook-sync tests passed"; else echo "FAILED: $fails test(s) failed"; exit 1; fi