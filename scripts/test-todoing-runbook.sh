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

require_text "$SKILL" "Integrated Todoing/OpenSpec task management" "integrated runtime mode"
require_text "$SKILL" "components.todoing.enabled: true" "Todoing precondition"
require_text "$SKILL" "components.openspec.enabled: true" "OpenSpec precondition"
require_text "$SKILL" "Do not run the installer as part of ordinary task management" "no installer rerun"
require_text "$SKILL" "never install or update it automatically" "no automatic OpenSpec CLI installation"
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
require_text "$TODOING_AGENT" "The Tester prepares tests from the OpenSpec scenarios" "runtime TEST FIRST"
require_text "$TODOING_AGENT" "test commands are recorded as" "runtime test execution semantics"
forbid_text "$TODOING_AGENT" "frozen next stage" "obsolete frozen stage"
forbid_text "$TODOING_AGENT" "Do not run OpenSpec archive" "obsolete Todoing-only completion"

require_text "$BOOTSTRAP" 'both `components.todoing.enabled` and' "bootstrap requires both components"
require_text "$BOOTSTRAP" "components.openspec.enabled" "bootstrap OpenSpec requirement"
require_text "$BOOTSTRAP" "exactly one linked OpenSpec change" "bootstrap task/change mapping"

for file in "$RU" "$EN"; do
  require_text "$file" '| `components.todoing.enabled` | `true`' "Todoing default"
  require_text "$file" '| `components.openspec.enabled` | `true`' "OpenSpec default"
  require_text "$file" "openspec.change" "external task reference"
  require_text "$file" "FR" "OpenSpec task decomposition"
  require_text "$file" "backlog → ready" "user approval transition"
  require_text "$file" "task.version.approve" "approved baseline"
  require_text "$file" "task.lock.acquire" "lock custody"
  require_text "$file" "task.review.add" "Review API"
  require_text "$file" "task.commit.finalize" "final commit marker"
  require_text "$file" "openspec archive <change-id> --yes" "successful archive"
  require_text "$file" "openspec archive <change-id> --yes --skip-specs" "cancellation archive"
  forbid_text "$file" "Todoing-only mode" "obsolete standalone mode"
  forbid_text "$file" "Режим Todoing без OpenSpec" "obsolete Russian standalone mode"
  forbid_text "$file" "one global task per project at a time" "unapproved fixed concurrency"
  forbid_text "$file" "одну активную глобальную задачу" "unapproved fixed concurrency"
done
require_text "$RU" "Обычные изменения проекта требуют одновременно включённых Todoing и" "Russian integrated precondition"
require_text "$EN" "Ordinary project changes require both Todoing and OpenSpec" "English integrated precondition"
require_text "$RU" "Независимый Reviewer обязателен" "Russian mandatory Reviewer"
require_text "$EN" "An independent Reviewer is mandatory" "English mandatory Reviewer"
require_text "$RU" "процедурным, а не технической защитой" "Russian honest access boundary"
require_text "$EN" "procedural, not technical enforcement" "English honest access boundary"
require_text "$RU" "дополнительный автоматизированный Review/verify-гейт" "Russian optional review gate semantics"
require_text "$EN" "additional automated Review/verify gate" "English optional review gate semantics"
require_text "$RU" "Тестировщик обязателен для кодовых изменений" "Russian mandatory TEST FIRST"
require_text "$EN" "The Tester is mandatory for code changes" "English mandatory TEST FIRST"
require_text "$RU" "при `false` команды тестирования пропускаются" "Russian optional test execution"
require_text "$EN" "test commands are skipped with status `SKIPPED`" "English optional test execution"

# Preserve API operations, statuses, and lock timing in both runbooks.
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

require_text "$RU" "только Todoing SQLite" "Russian snapshot restore boundary"
require_text "$EN" "only Todoing SQLite" "English snapshot restore boundary"
require_text "$RU" "expected_sha256" "Russian snapshot checksum binding"
require_text "$EN" "expected_sha256" "English snapshot checksum binding"
require_text "$RU" "safety snapshot" "Russian pre-restore safety snapshot"
require_text "$EN" "safety snapshot" "English pre-restore safety snapshot"

RU_COMPLETION=$(mktemp)
EN_COMPLETION=$(mktemp)
RU_CANCELLATION=$(mktemp)
EN_CANCELLATION=$(mktemp)
trap 'rm -f "$RU_COMPLETION" "$EN_COMPLETION" "$RU_CANCELLATION" "$EN_CANCELLATION"' EXIT
sed -n '/^### 6\.5\./,/^### 6\.6\./p' "$RU" > "$RU_COMPLETION"
sed -n '/^### 6\.5\./,/^### 6\.6\./p' "$EN" > "$EN_COMPLETION"
sed -n '/Любой агент может рекомендовать отмену/,$p' "$RU_COMPLETION" > "$RU_CANCELLATION"
sed -n '/Any agent may recommend cancellation/,$p' "$EN_COMPLETION" > "$EN_CANCELLATION"
require_order "$RU_COMPLETION" "Russian completion sequence" \
  "Review approved" "Acceptance checks" "openspec archive <change-id> --yes" \
  "Git merge" "task.commit.finalize" "task.status.set" "task.lock.release"
require_order "$EN_COMPLETION" "English completion sequence" \
  "Review approved" "Acceptance checks" "openspec archive <change-id> --yes" \
  "Git merge" "task.commit.finalize" "task.status.set" "task.lock.release"
require_order "$RU_CANCELLATION" "Russian cancellation sequence" \
  "task.cancel" "openspec archive <change-id> --yes --skip-specs" "task.lock.release"
require_order "$EN_CANCELLATION" "English cancellation sequence" \
  "task.cancel" "openspec archive <change-id> --yes --skip-specs" "task.lock.release"

if (( FAIL )); then exit 1; fi
python3 "$ROOT/scripts/test-todoing-config.py"
echo "PASS bilingual integrated Todoing/OpenSpec runbook contract"
