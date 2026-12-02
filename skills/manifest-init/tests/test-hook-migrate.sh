#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MIGRATE=$ROOT/scripts/hook-migrate.pl
INSTALL=$ROOT/scripts/install.sh
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0

sha256_of(){ sha256sum "$1" | awk '{print $1}'; }

# mk_cfg DIR — write a valid format_version 1 config (NO hooks section) plus a
# matching checksum, so the migrator can run against it.
mk_cfg(){
  local d=$1
  mkdir -p "$d/.manifest"
  cat >"$d/.manifest/manifest.yaml" <<'YAML'
format_version: 1
project:
  name: "demo"
  tracks: code
  created: "2026-11-30"
components:
  todoing:
    enabled: false
  openspec:
    enabled: false
checks:
  workflow_preflight:
    enabled: false
  git_hooks:
    enabled: false
YAML
  printf 'sha256sum:%s\n' "$(sha256_of "$d/.manifest/manifest.yaml")" \
    >"$d/.manifest/manifest.yaml.checksum"
}

run(){ perl "$MIGRATE" "$1/.manifest/manifest.yaml" "$1/.manifest/manifest.yaml.checksum"; }

# ===========================================================================
# 1. No implicit migration: install.sh must NOT invoke hook-migrate.pl.
#    The migrator is only ever run when explicitly invoked. A comment that
#    merely mentions the migrator is allowed; an actual invocation is not.
# ===========================================================================
if grep -v '^[[:space:]]*#' "$INSTALL" | grep -q 'hook-migrate'; then
  echo "FAIL install.sh invokes hook-migrate (implicit migration)"; fails=$((fails+1));
fi

# ===========================================================================
# 2. Explicit migration: valid config without hooks -> hooks section added,
#    all defaults disabled, pre-existing values preserved, checksum updated.
# ===========================================================================
mk_cfg "$TMP/explicit"
cp "$TMP/explicit/.manifest/manifest.yaml" "$TMP/explicit-before.yaml"
out=$(run "$TMP/explicit") || { echo "FAIL explicit exit"; fails=$((fails+1)); }
echo "$out" | grep -q '"status":"migrated"' || { echo "FAIL explicit status"; fails=$((fails+1)); }
echo "$out" | grep -q '"checksum_updated":true' || { echo "FAIL explicit checksum_updated"; fails=$((fails+1)); }
# hooks section present with the default write-gate policy
grep -q '^hooks:$' "$TMP/explicit/.manifest/manifest.yaml" || { echo "FAIL explicit hooks section"; fails=$((fails+1)); }
grep -q 'default policy: Manifest write gate' "$TMP/explicit/.manifest/manifest.yaml" || { echo "FAIL explicit policy comment"; fails=$((fails+1)); }
grep -q '^    session:$' "$TMP/explicit/.manifest/manifest.yaml" || { echo "FAIL explicit session group"; fails=$((fails+1)); }
grep -A1 '^    session:$' "$TMP/explicit/.manifest/manifest.yaml" | grep -q 'enabled: true' || { echo "FAIL explicit session group not enabled"; fails=$((fails+1)); }
grep -A1 '^        project_context:$' "$TMP/explicit/.manifest/manifest.yaml" | grep -q 'enabled: true' || { echo "FAIL explicit project_context not enabled"; fails=$((fails+1)); }
grep -q 'event: SessionStart' "$TMP/explicit/.manifest/manifest.yaml" || { echo "FAIL explicit hook event"; fails=$((fails+1)); }
# the write gate is enabled by default (spec: write_guard group + task_write_gate)
grep -q '^    write_guard:$' "$TMP/explicit/.manifest/manifest.yaml" || { echo "FAIL explicit write_guard group missing"; fails=$((fails+1)); }
grep -A1 '^    write_guard:$' "$TMP/explicit/.manifest/manifest.yaml" | grep -q 'enabled: true' || { echo "FAIL explicit write_guard group not enabled"; fails=$((fails+1)); }
grep -A1 '^        task_write_gate:$' "$TMP/explicit/.manifest/manifest.yaml" | grep -q 'enabled: true' || { echo "FAIL explicit task_write_gate not enabled"; fails=$((fails+1)); }
# 5. Preservation: every pre-existing line survives (diff shows only additions)
if diff "$TMP/explicit-before.yaml" "$TMP/explicit/.manifest/manifest.yaml" | grep -q '^<'; then
  echo "FAIL explicit pre-existing line removed/changed"; fails=$((fails+1))
fi
# 6. Checksum validity after migration: stored checksum matches new content
actual=$(sha256_of "$TMP/explicit/.manifest/manifest.yaml")
stored=$(sed 's/^sha256sum://' "$TMP/explicit/.manifest/manifest.yaml.checksum")
[[ "$actual" == "$stored" ]] || { echo "FAIL explicit checksum mismatch after migration"; fails=$((fails+1)); }

# ===========================================================================
# 3. Checksum mismatch abort: tampered config -> abort, no write, unchanged.
# ===========================================================================
mk_cfg "$TMP/tamper"
printf '\n# tamper\n' >>"$TMP/tamper/.manifest/manifest.yaml"
cp "$TMP/tamper/.manifest/manifest.yaml" "$TMP/tamper-pre.yaml"
cp "$TMP/tamper/.manifest/manifest.yaml.checksum" "$TMP/tamper-pre-checksum"
if out=$(run "$TMP/tamper" 2>&1); then
  echo "FAIL tamper accepted"; fails=$((fails+1))
else
  echo "$out" | grep -q 'CHECKSUM_MISMATCH' || { echo "FAIL tamper code"; fails=$((fails+1)); }
fi
cmp -s "$TMP/tamper-pre.yaml" "$TMP/tamper/.manifest/manifest.yaml" \
  || { echo "FAIL tamper manifest changed"; fails=$((fails+1)); }
cmp -s "$TMP/tamper-pre-checksum" "$TMP/tamper/.manifest/manifest.yaml.checksum" \
  || { echo "FAIL tamper checksum changed"; fails=$((fails+1)); }

# ===========================================================================
# 4. Idempotent guard: config already has hooks -> abort HOOKS_ALREADY_PRESENT.
# ===========================================================================
mkdir -p "$TMP/idem/.manifest"
cat >"$TMP/idem/.manifest/manifest.yaml" <<'YAML'
format_version: 1
project:
  name: "demo"
hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: true
          event: SessionStart
          depends_on: []
YAML
printf 'sha256sum:%s\n' "$(sha256_of "$TMP/idem/.manifest/manifest.yaml")" \
  >"$TMP/idem/.manifest/manifest.yaml.checksum"
cp "$TMP/idem/.manifest/manifest.yaml" "$TMP/idem-pre.yaml"
cp "$TMP/idem/.manifest/manifest.yaml.checksum" "$TMP/idem-pre-checksum"
if out=$(run "$TMP/idem" 2>&1); then
  echo "FAIL idem accepted"; fails=$((fails+1))
else
  echo "$out" | grep -q 'HOOKS_ALREADY_PRESENT' || { echo "FAIL idem code"; fails=$((fails+1)); }
fi
cmp -s "$TMP/idem-pre.yaml" "$TMP/idem/.manifest/manifest.yaml" \
  || { echo "FAIL idem manifest changed"; fails=$((fails+1)); }
cmp -s "$TMP/idem-pre-checksum" "$TMP/idem/.manifest/manifest.yaml.checksum" \
  || { echo "FAIL idem checksum changed"; fails=$((fails+1)); }

# ===========================================================================
# Summary
# ===========================================================================
if (( fails == 0 )); then
  echo "OK: all hook-migrate tests passed"
else
  echo "FAIL: $fails hook-migrate test(s) failed"
  exit 1
fi