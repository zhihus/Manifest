#!/usr/bin/env bash
# test-hook-dispatch.sh — regression suite for the Manifest hook dispatcher
# (manifest-hook-dispatch.pl). Runs the REAL dispatcher against real handler
# fixtures and verifies the fail-closed contract:
#   * unknown handler ID          -> refused (non-zero, UNKNOWN_HOOK_ID);
#   * malformed handler stdout    -> refused (non-zero, MALFORMED_OUTPUT);
#   * plain-text / JSON-object    -> passed through unchanged (exit 0);
#   * blocking handler protocol   -> deny JSON + exit 0 on protected path,
#                                    empty stdout + exit 0 otherwise;
#   * timeout                     -> child killed, dispatcher exits 124, and
#                                    returns well before the child would finish
#                                    (proof the child was terminated).
#
# Fixture handlers (sleep_handler.pl, fixture_handler.pl) live in the approved
# hook root but are NOT in the production catalog; they are registered through
# the MANIFEST_HOOK_CATALOG extension so the production catalog stays free of
# test fixtures (fix #6).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DISPATCH=$ROOT/scripts/manifest-hook-dispatch.pl
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; fails=0

# Register fixture handlers through the extension catalog. The production
# catalog (hook-catalog.json) already contains write_guard/manifest_config_write_guard
# and session/project_context; the fixture IDs below are added here.
cat >"$TMP/catalog.json" <<'JSON'
{
  "g/bad_json": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/plain":    { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/json_obj": { "handler": "fixture_handler.pl", "contract": "allow" },
  "g/sleep":    { "handler": "sleep_handler.pl",   "contract": "allow" }
}
JSON
export MANIFEST_TEST_MODE=1
export MANIFEST_HOOK_CATALOG="$TMP/catalog.json"

# dispatch HOOKID TIMEOUT_MS EVENT_JSON [FIXTURE_MODE] — run the real
# dispatcher, capture stdout into DISP_OUT, and return the dispatcher's exit
# code. FIXTURE_MODE selects the fixture_handler.pl payload (ignored by the
# sleep and production handlers).
DISP_OUT=
dispatch(){
  local id="$1" tmo="$2" ev="$3" mode="${4:-}" rc
  DISP_OUT=$(printf '%s' "$ev" | MANIFEST_FIXTURE_MODE="$mode" perl "$DISPATCH" "$id" "$tmo" 2>/dev/null)
  rc=$?
  return $rc
}

EV_EMPTY='{"hook_event_name":"SessionStart","session_id":"s1"}'
EV_PROTECTED='{"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/proj/.manifest/manifest.yaml"}}'
EV_SAFE='{"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/proj/src/main.c"}}'

# --- 1. unknown handler ID -> refused (non-zero) ---
if dispatch "g/unknown_handler" 60000 "$EV_EMPTY"; then
  echo "FAIL unknown accepted"; fails=$((fails+1));
else
  rc=$?
  # non-zero status is the contract; the code is UNKNOWN_HOOK_ID.
  [[ $rc -ne 0 ]] || { echo "FAIL unknown rc not non-zero"; fails=$((fails+1)); }
fi

# --- 2. malformed handler stdout (starts with '{', not a JSON object) -> refused ---
if dispatch "g/bad_json" 60000 "$EV_EMPTY" bad_json; then
  echo "FAIL bad_json accepted"; fails=$((fails+1));
else
  rc=$?
  [[ $rc -ne 0 ]] || { echo "FAIL bad_json rc not non-zero"; fails=$((fails+1)); }
fi

# --- 3. plain-text handler stdout -> passed through unchanged (exit 0) ---
if dispatch "g/plain" 60000 "$EV_EMPTY" plain; then
  [[ "$DISP_OUT" == "fixture plain-text output" ]] || { echo "FAIL plain passthrough: got '$DISP_OUT'"; fails=$((fails+1)); }
else
  echo "FAIL plain exit non-zero"; fails=$((fails+1));
fi

# --- 4. JSON-object handler stdout -> passed through unchanged (exit 0) ---
if dispatch "g/json_obj" 60000 "$EV_EMPTY" json_obj; then
  [[ "$DISP_OUT" == *'"decision":"allow"'* ]] || { echo "FAIL json_obj passthrough: got '$DISP_OUT'"; fails=$((fails+1)); }
else
  echo "FAIL json_obj exit non-zero"; fails=$((fails+1));
fi

# --- 5. blocking handler protocol: protected path -> structured deny + exit 0 ---
if dispatch "write_guard/manifest_config_write_guard" 60000 "$EV_PROTECTED"; then
  [[ "$DISP_OUT" == *'"permissionDecision":"deny"'* ]] || { echo "FAIL blocking deny JSON missing: '$DISP_OUT'"; fails=$((fails+1)); }
  [[ "$DISP_OUT" == *'"hookEventName":"PreToolUse"'* ]] || { echo "FAIL blocking hookEventName missing"; fails=$((fails+1)); }
  [[ "$DISP_OUT" == *'"permissionDecisionReason"'* ]] || { echo "FAIL blocking deny reason missing"; fails=$((fails+1)); }
else
  rc=$?
  echo "FAIL blocking deny returned hook error rc=$rc (expected successful protocol response)"
  fails=$((fails+1))
fi

# --- 6. blocking handler protocol: safe path -> allow (exit 0, empty stdout) ---
if dispatch "write_guard/manifest_config_write_guard" 60000 "$EV_SAFE"; then
  [[ -z "$DISP_OUT" ]] || { echo "FAIL blocking safe stdout not empty: '$DISP_OUT'"; fails=$((fails+1)); }
else
  echo "FAIL blocking safe should allow (exit 0)"; fails=$((fails+1));
fi

# --- 7. timeout: child killed, dispatcher exits 124, returns fast ---
# The handler sleeps 10s; the dispatcher's child timeout is (2000-1000)=1000ms.
# If the child were NOT killed, the dispatcher would block ~10s. A fast return
# (< 5s) plus exit 124 proves the child was terminated.
start=$(date +%s)
export MANIFEST_SLEEP_SECONDS=10
if dispatch "g/sleep" 2000 "$EV_EMPTY"; then
  echo "FAIL timeout should be non-zero"; fails=$((fails+1));
else
  rc=$?
  end=$(date +%s)
  elapsed=$((end - start))
  [[ $rc -eq 124 ]] || { echo "FAIL timeout rc=$rc (want 124)"; fails=$((fails+1)); }
  [[ $elapsed -lt 5 ]] || { echo "FAIL timeout took ${elapsed}s (child not killed)"; fails=$((fails+1)); }
fi

# --- 8. timeout also covers waitpid after the handler closes stdout ---
start=$(date +%s)
export MANIFEST_SLEEP_CLOSE_STDOUT=1
if dispatch "g/sleep" 2000 "$EV_EMPTY"; then
  echo "FAIL closed-stdout timeout should be non-zero"; fails=$((fails+1));
else
  rc=$?
  end=$(date +%s)
  elapsed=$((end - start))
  [[ $rc -eq 124 ]] || { echo "FAIL closed-stdout timeout rc=$rc (want 124)"; fails=$((fails+1)); }
  [[ $elapsed -lt 5 ]] || { echo "FAIL closed-stdout timeout took ${elapsed}s"; fails=$((fails+1)); }
fi

# --- 9. timeout kills handler descendants, not only the direct child ---
if [[ "${OSTYPE:-}" != msys* && "${OSTYPE:-}" != cygwin* ]]; then
  marker="$TMP/descendant-survived"
  rm -f "$marker"
  export MANIFEST_SLEEP_SPAWN_DESCENDANT=1
  export MANIFEST_SLEEP_DESCENDANT_MARKER="$marker"
  export MANIFEST_SLEEP_CLOSE_STDOUT=0
  if dispatch "g/sleep" 2000 "$EV_EMPTY"; then
    echo "FAIL descendant timeout should be non-zero"; fails=$((fails+1));
  else
    rc=$?
    [[ $rc -eq 124 ]] || { echo "FAIL descendant timeout rc=$rc (want 124)"; fails=$((fails+1)); }
  fi
  sleep 4
  [[ ! -e "$marker" ]] || { echo "FAIL descendant survived dispatcher timeout"; fails=$((fails+1)); }
  unset MANIFEST_SLEEP_SPAWN_DESCENDANT MANIFEST_SLEEP_DESCENDANT_MARKER
fi

# --- 10. production mode ignores the test catalog extension ---
unset MANIFEST_TEST_MODE
if printf '%s' "$EV_EMPTY" | perl "$DISPATCH" "g/sleep" 60000 >/dev/null 2>&1; then
  echo "FAIL production dispatcher accepted test-only catalog ID"; fails=$((fails+1));
fi

if [[ $fails -gt 0 ]]; then echo "test-hook-dispatch: $fails failure(s)"; exit 1; fi
echo "test-hook-dispatch: all checks passed"