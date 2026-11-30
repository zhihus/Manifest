#!/usr/bin/env bash
# Regression checks for the integrated Todoing/OpenSpec Manifest workflow.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RU="$ROOT/workflow/README.ru.md"
EN="$ROOT/workflow/README.en.md"
BOOTSTRAP="$ROOT/skills/manifest-init/references/todoing-bootstrap.md"
SKILL="$ROOT/skills/manifest-init/SKILL.md"
TODOING_AGENT="$ROOT/skills/manifest-init/references/todoing-agent-workflow.md"
CONTRACT_RU="$ROOT/docs/architecture/todoing-contract.ru.md"
CONTRACT_EN="$ROOT/docs/architecture/todoing-contract.en.md"
FAIL=0

fail() { printf 'FAIL %s\n' "$1"; FAIL=1; }
require_text() {
  local file=$1 needle=$2 label=$3
  grep -Fq -- "$needle" "$file" || fail "$label: missing '$needle' in ${file#"$ROOT"/}"
}
forbid_text() {
  local file=$1 needle=$2 label=$3
  ! grep -Fq -- "$needle" "$file" || fail "$label: obsolete text '$needle' in ${file#"$ROOT"/}"
}
require_order() {
  local file=$1 label=$2; shift 2
  local previous=0 line needle
  for needle in "$@"; do
    line=$(grep -nF -- "$needle" "$file" | head -n 1 | cut -d: -f1 || true)
    if [[ -z $line || $line -le $previous ]]; then
      fail "$label: missing or out-of-order '$needle'"
      return
    fi
    previous=$line
  done
}

for file in "$CONTRACT_RU" "$CONTRACT_EN" "$BOOTSTRAP" "$TODOING_AGENT" "$RU" "$EN"; do
  require_text "$file" "todoing --json api" "JSON API CLI syntax"
  forbid_text "$file" "todoing api --json" "incorrect JSON API CLI syntax"
  require_text "$file" "6acca6087fbd4b39ad0dcd5f12db52dc4d84b163" "compatible Todoing build"
done

# Skill selection and packaged runtime contract.
require_text "$SKILL" "Integrated Todoing/OpenSpec task management" "integrated runtime mode"
require_text "$SKILL" "components.todoing.enabled: true" "Todoing precondition"
require_text "$SKILL" "components.openspec.enabled: true" "OpenSpec precondition"
require_text "$SKILL" "Do not run the installer as part of ordinary task management" "no installer rerun"
require_text "$SKILL" "Do not copy the packaged workflow reference into project context files" "reference remains packaged"
forbid_text "$SKILL" "frozen next stage" "obsolete frozen stage"
forbid_text "$SKILL" "standalone Todoing task management" "obsolete standalone workflow"

for needle in \
  "One global Todoing task maps to exactly one OpenSpec change" \
  "task.external-ref.add" "task.version.approve" "task.lock.acquire" \
  "task.review.add" "task.commit.finalize" "openspec archive <change-id> --yes" \
  "openspec archive <change-id> --yes --skip-specs" \
  "Only the user may approve execution" \
  "actor_id" "not authentication" "does not set a limit"; do
  require_text "$TODOING_AGENT" "$needle" "integrated runtime workflow"
done
forbid_text "$TODOING_AGENT" "frozen next stage" "obsolete frozen stage"
forbid_text "$TODOING_AGENT" "Do not run OpenSpec archive" "obsolete Todoing-only completion"

require_text "$BOOTSTRAP" "both `components.todoing.enabled` and" "bootstrap requires both components"
require_text "$BOOTSTRAP" "components.openspec.enabled" "bootstrap OpenSpec requirement"
require_text "$BOOTSTRAP" "exactly one linked OpenSpec change" "bootstrap task/change mapping"

# Both languages must agree on defaults, mandatory linkage and lifecycle.
for file in "$RU" "$EN"; do
  require_text "$file" "| `components.todoing.enabled` | `true`" "Todoing default"
  require_text "$file" "| `components.openspec.enabled` | `true`" "OpenSpec default"
  require_text "$file" "ordinary project changes" "integrated workflow precondition"
  require_text "$file" "openspec.change" "external task reference"
  require_text "$file" "FR" "OpenSpec task decomposition"
  require_text "$file" "backlog → ready" "user approval transition"
  require_text "$file" "task.version.approve" "approved baseline"
  require_text "$file" "task.lock.acquire" "lock custody"
  require_text "$file" "task.review.add" "Review API"
  require_text "$file" "task.commit.finalize" "final commit marker"
  require_text "$file" "openspec archive <change-id> --yes" "successful archive"
  require_text "$file" "openspec archive <change-id> --yes --skip-specs" "cancellation archive"
  require_text "$file" "independent" "independent Reviewer"
  require_text "$file" "procedural" "honest access boundary"
  forbid_text "$file" "Todoing-only mode" "obsolete standalone mode"
  forbid_text "$file" "Режим Todoing без OpenSpec" "obsolete Russian standalone mode"
  forbid_text "$file" "one global task per project at a time" "unapproved fixed concurrency"
  forbid_text "$file" "одну активную глобальную задачу" "unapproved fixed concurrency"
done

require_text "$RU" "Независимый Reviewer обязателен" "mandatory independent Reviewer"
require_text "$EN" "An independent Reviewer is mandatory" "mandatory independent Reviewer"
require_text "$RU" "дополнительный автоматизированный Review/verify-гейт" "optional review gate semantics"
require_text "$EN" "additional automated Review/verify gate" "optional review gate semantics"

# Preserve the exact lifecycle ordering.
require_order "$TODOING_AGENT" "runtime successful completion" \
  "Review" "verified" "openspec archive <change-id> --yes" \
  "merge the Git branch" "task.commit.finalize" "task.status.set" "task.lock.release"
require_order "$TODOING_AGENT" "runtime cancellation" \
  "task.cancel" "openspec archive <change-id> --yes --skip-specs" "release the lock"

# Preserve the API contract, statuses, and lock timing in both runbooks.
for file in "$RU" "$EN"; do
  for op in store.init store.info store.verify task.create task.external-ref.add \
    task.version.approve task.lock.acquire task.lock.heartbeat task.lock.release \
    task.lock.recover task.status.set task.review.add task.commit.finalize task.cancel \
    task.dependency.list task.get task.version.list task.history.list task.review.list \
    task.external-ref.list store.snapshot store.snapshot.verify store.snapshot.restore; do
    require_text "$file" "$op" "Todoing API operation"
  done
  for status in backlog ready in_progress review verified completed; do
    require_text "$file" "$status" "task lifecycle status"
  done
  require_text "$file" "720" "lock lease duration"
  require_text "$file" "heartbeat_seconds = 60" "heartbeat configuration"
  require_text "$file" "stale_lock" "stale lock handling"
done

require_text "$RU" "только Todoing SQLite" "snapshot restore boundary"
require_text "$EN" "only Todoing SQLite" "snapshot restore boundary"
require_text "$RU" "expected_sha256" "snapshot checksum binding"
require_text "$EN" "expected_sha256" "snapshot checksum binding"
require_text "$RU" "safety snapshot" "pre-restore safety snapshot"
require_text "$EN" "safety snapshot" "pre-restore safety snapshot"

if (( FAIL )); then exit 1; fi
python3 "$ROOT/scripts/test-todoing-config.py"
echo "PASS bilingual integrated Todoing/OpenSpec runbook contract"
