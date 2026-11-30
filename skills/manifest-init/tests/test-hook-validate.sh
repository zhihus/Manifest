#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); VALIDATE=$ROOT/scripts/hook-validate.pl
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0
mk_fix(){ mkdir -p "$1/.manifest"; }
run(){ perl "$VALIDATE" "$1/.manifest/manifest.yaml"; }

# --- happy path: all enabled, deps satisfied -> all effective ---
mk_fix "$TMP/happy"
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
          depends_on: [project_context]
YAML
out=$(run "$TMP/happy") || { echo "FAIL happy exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"valid":true' || { echo "FAIL happy valid"; fails=$((fails+1)); }
echo "$out" | grep -q '"effective":\["session/project_context","write_guard/task_exists"\]' || { echo "FAIL happy effective set"; fails=$((fails+1)); }
echo "$out" | grep -q '"ineffective":\[\]' || { echo "FAIL happy ineffective empty"; fails=$((fails+1)); }

# --- no hooks section -> valid, empty effective set ---
mk_fix "$TMP/nohooks"
cat >"$TMP/nohooks/.manifest/manifest.yaml" <<'YAML'
project:
  name: demo
components:
  todoing:
    enabled: true
YAML
out=$(run "$TMP/nohooks") || { echo "FAIL nohooks exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"valid":true' || { echo "FAIL nohooks valid"; fails=$((fails+1)); }
echo "$out" | grep -q '"effective":\[\]' || { echo "FAIL nohooks effective empty"; fails=$((fails+1)); }
echo "$out" | grep -q '"ineffective":\[\]' || { echo "FAIL nohooks ineffective empty"; fails=$((fails+1)); }

# --- unknown dependency -> validation fails, no effective output ---
mk_fix "$TMP/unknown"
cat >"$TMP/unknown/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: [ghost]
YAML
if out=$(run "$TMP/unknown" 2>&1); then echo "FAIL unknown accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q '"valid":false' || { echo "FAIL unknown valid flag"; fails=$((fails+1)); }
  echo "$out" | grep -q 'UNKNOWN_DEPENDENCY' || { echo "FAIL unknown code"; fails=$((fails+1)); }
  echo "$out" | grep -q "hook 'a/h1' depends on unknown hook 'ghost'" || { echo "FAIL unknown message"; fails=$((fails+1)); }
fi

# --- dependency cycle -> validation fails with cycle path ---
mk_fix "$TMP/cycle"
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
  echo "$out" | grep -q '"valid":false' || { echo "FAIL cycle valid flag"; fails=$((fails+1)); }
  echo "$out" | grep -q 'CYCLE' || { echo "FAIL cycle code"; fails=$((fails+1)); }
  echo "$out" | grep -q 'a/h1 -> a/h2 -> a/h1' || { echo "FAIL cycle path"; fails=$((fails+1)); }
fi

# --- individual prerequisite disabled with active dependents ---
# disabling project_context makes task_exists ineffective (omitted from effective set)
mk_fix "$TMP/prereq"
cat >"$TMP/prereq/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: false
          event: SessionStart
          depends_on: []
    write_guard:
      enabled: true
      hooks:
        task_exists:
          enabled: true
          event: PreToolUse
          depends_on: [session/project_context]
YAML
out=$(run "$TMP/prereq") || { echo "FAIL prereq exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"valid":true' || { echo "FAIL prereq valid"; fails=$((fails+1)); }
echo "$out" | grep -q '"effective":\[\]' || { echo "FAIL prereq effective empty"; fails=$((fails+1)); }
echo "$out" | grep -q '"ineffective":\["session/project_context","write_guard/task_exists"\]' || { echo "FAIL prereq dependents affected"; fails=$((fails+1)); }

# --- cross-group prerequisite group disabled ---
# session group disabled -> task_exists in write_guard becomes ineffective
mk_fix "$TMP/xgroup"
cat >"$TMP/xgroup/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    session:
      enabled: false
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
          depends_on: [session/project_context]
YAML
out=$(run "$TMP/xgroup") || { echo "FAIL xgroup exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"valid":true' || { echo "FAIL xgroup valid"; fails=$((fails+1)); }
echo "$out" | grep -q '"effective":\[\]' || { echo "FAIL xgroup effective empty"; fails=$((fails+1)); }
echo "$out" | grep -q '"ineffective":\["session/project_context","write_guard/task_exists"\]' || { echo "FAIL xgroup dependents affected"; fails=$((fails+1)); }

# --- duplicate hook id -> validation fails ---
mk_fix "$TMP/dup"
cat >"$TMP/dup/.manifest/manifest.yaml" <<'YAML'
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
          event: PreToolUse
          depends_on: []
YAML
if out=$(run "$TMP/dup" 2>&1); then echo "FAIL dup accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'DUPLICATE_ID' || { echo "FAIL dup code"; fails=$((fails+1)); }
fi

# --- duplicate hook ID in the SAME group -> validation fails ---
mk_fix "$TMP/dupsame"
cat >"$TMP/dupsame/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: []
        h1:
          enabled: false
          event: PostToolUse
          depends_on: []
YAML
if out=$(run "$TMP/dupsame" 2>&1); then echo "FAIL dupsame accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'DUPLICATE_ID' || { echo "FAIL dupsame code"; fails=$((fails+1)); }
fi

# --- missing group reference -> validation fails ---
mk_fix "$TMP/mgroup"
cat >"$TMP/mgroup/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: [nope/h1]
YAML
if out=$(run "$TMP/mgroup" 2>&1); then echo "FAIL mgroup accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'MISSING_GROUP' || { echo "FAIL mgroup code"; fails=$((fails+1)); }
fi

# --- missing enabled -> validation fails (no coercion to false) ---
mk_fix "$TMP/noenabled"
cat >"$TMP/noenabled/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      hooks:
        h1:
          event: PreToolUse
          depends_on: []
YAML
if out=$(run "$TMP/noenabled" 2>&1); then echo "FAIL noenabled accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'INVALID_BOOLEAN' || { echo "FAIL noenabled code"; fails=$((fails+1)); }
fi

# --- incorrect (non-boolean) enabled -> validation fails ---
mk_fix "$TMP/badbool"
cat >"$TMP/badbool/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: yes
      hooks:
        h1:
          enabled: 1
          event: PreToolUse
          depends_on: []
YAML
if out=$(run "$TMP/badbool" 2>&1); then echo "FAIL badbool accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'INVALID_BOOLEAN: group' || { echo "FAIL badbool group code"; fails=$((fails+1)); }
  echo "$out" | grep -q 'INVALID_BOOLEAN: hook' || { echo "FAIL badbool hook code"; fails=$((fails+1)); }
fi

# --- empty matcher value -> validation fails ---
mk_fix "$TMP/emptymatcher"
cat >"$TMP/emptymatcher/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          matcher: ""
          depends_on: []
YAML
if out=$(run "$TMP/emptymatcher" 2>&1); then echo "FAIL emptymatcher accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'INVALID_MATCHER' || { echo "FAIL emptymatcher code"; fails=$((fails+1)); }
fi

# --- duplicate group declaration -> validation fails ---
mk_fix "$TMP/dupgroup"
cat >"$TMP/dupgroup/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    a:
      enabled: true
      hooks:
        h1:
          enabled: true
          event: PreToolUse
          depends_on: []
    a:
      enabled: false
      hooks:
        h2:
          enabled: true
          event: PreToolUse
          depends_on: []
YAML
if out=$(run "$TMP/dupgroup" 2>&1); then echo "FAIL dupgroup accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'DUPLICATE_GROUP' || { echo "FAIL dupgroup code"; fails=$((fails+1)); }
fi

# --- invalid identifier (group and hook) -> validation fails ---
mk_fix "$TMP/badid"
cat >"$TMP/badid/.manifest/manifest.yaml" <<'YAML'
hooks:
  groups:
    bad-group:
      enabled: true
      hooks:
        bad-hook-id:
          enabled: true
          event: PreToolUse
          depends_on: []
YAML
if out=$(run "$TMP/badid" 2>&1); then echo "FAIL badid accepted"; fails=$((fails+1)); else
  echo "$out" | grep -q 'INVALID_ID: group' || { echo "FAIL badid group code"; fails=$((fails+1)); }
  echo "$out" | grep -q 'INVALID_ID: hook' || { echo "FAIL badid hook code"; fails=$((fails+1)); }
fi

echo "Regression failures: $fails"
((fails == 0))