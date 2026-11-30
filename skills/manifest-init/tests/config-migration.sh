#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL="$SCRIPT_DIR/../scripts/install.sh"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
hash_file() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'
  fi
}
init_project() {
  mkdir -p "$1"
  git -C "$1" init -q
}
write_valid_config() {
  local file="$1"
  cat >"$file" <<'YAML'
format_version: 1
project:
  name: "migration-test"
  tracks: none
  created: "2026-11-30"
components:
  todoing:
    enabled: true
  openspec:
    enabled: true
context_files:
  agents:
    enabled: false
  llm-navigation:
    enabled: false
  versioning:
    enabled: false
  releases:
    enabled: false
  logging:
    enabled: false
  code-rules:
    enabled: false
  test-rules:
    enabled: false
  commit-rules:
    enabled: false
  version:
    enabled: false
  llmignore:
    enabled: false
checks:
  workflow_preflight:
    enabled: false
  git_hooks:
    enabled: false
  git_checks:
    enabled: false
  openspec_validation:
    enabled: false
  tests:
    enabled: false
  review_gate:
    enabled: false
  additional_gates:
    enabled: false
YAML
}

# 1. Valid legacy pair migrates byte-for-byte and remains checksum-valid.
p="$ROOT/valid"
init_project "$p"
mkdir -p "$p/.manifest"
write_valid_config "$p/.manifest/manifest.yaml"
cp "$p/.manifest/manifest.yaml" "$ROOT/original.yaml"
printf 'sha256sum:%s\n' "$(hash_file "$p/.manifest/manifest.yaml")" >"$p/.manifest/manifest.yaml.checksum"
bash "$INSTALL" --project "$p" --project-name migration-test --purpose test --tracks none >/dev/null
[[ -f "$p/.manifest/settings.yaml" ]] || fail "new settings.yaml was not created"
[[ -f "$p/.manifest/settings.yaml.sha256" ]] || fail "new checksum was not created"
cmp -s "$ROOT/original.yaml" "$p/.manifest/settings.yaml" || fail "migration changed YAML bytes"
[[ ! -e "$p/.manifest/manifest.yaml" && ! -e "$p/.manifest/manifest.yaml.checksum" ]] || fail "legacy pair was not removed"
[[ "$(sed 's/^sha256sum://' "$p/.manifest/settings.yaml.sha256")" == "$(hash_file "$p/.manifest/settings.yaml")" ]] || fail "new checksum is invalid"

# 2. Invalid legacy checksum fails without changing or deleting legacy data.
p="$ROOT/invalid-checksum"
init_project "$p"
mkdir -p "$p/.manifest"
write_valid_config "$p/.manifest/manifest.yaml"
cp "$p/.manifest/manifest.yaml" "$ROOT/invalid-original.yaml"
printf 'sha256sum:invalid\n' >"$p/.manifest/manifest.yaml.checksum"
if bash "$INSTALL" --project "$p" --project-name migration-test --purpose test --tracks none >/dev/null 2>&1; then fail "invalid checksum was accepted"; fi
cmp -s "$ROOT/invalid-original.yaml" "$p/.manifest/manifest.yaml" || fail "invalid legacy YAML was changed"
[[ ! -e "$p/.manifest/settings.yaml" ]] || fail "new config appeared after checksum failure"

# 3. Ambiguous old+new layout fails closed and preserves both files.
p="$ROOT/ambiguous"
init_project "$p"
mkdir -p "$p/.manifest"
write_valid_config "$p/.manifest/manifest.yaml"
cp "$p/.manifest/manifest.yaml" "$ROOT/ambiguous-old.yaml"
printf 'sha256sum:%s\n' "$(hash_file "$p/.manifest/manifest.yaml")" >"$p/.manifest/manifest.yaml.checksum"
write_valid_config "$p/.manifest/settings.yaml"
cp "$p/.manifest/settings.yaml" "$ROOT/ambiguous-new.yaml"
printf 'sha256sum:%s\n' "$(hash_file "$p/.manifest/settings.yaml")" >"$p/.manifest/settings.yaml.sha256"
if bash "$INSTALL" --project "$p" --project-name migration-test --purpose test --tracks none >/dev/null 2>&1; then fail "ambiguous config layout was accepted"; fi
cmp -s "$ROOT/ambiguous-old.yaml" "$p/.manifest/manifest.yaml" || fail "legacy config changed in ambiguous layout"
cmp -s "$ROOT/ambiguous-new.yaml" "$p/.manifest/settings.yaml" || fail "new config changed in ambiguous layout"

# 4. Fresh initialization creates only the new Manifest config names.
p="$ROOT/fresh"
init_project "$p"
bash "$INSTALL" --project "$p" --project-name fresh --purpose test --tracks none >/dev/null
[[ -f "$p/.manifest/settings.yaml" && -f "$p/.manifest/settings.yaml.sha256" ]] || fail "fresh init did not create new config pair"
[[ ! -e "$p/.manifest/manifest.yaml" && ! -e "$p/.manifest/manifest.yaml.checksum" ]] || fail "fresh init created legacy config names"

echo "PASS: config migration and fail-closed cases"
