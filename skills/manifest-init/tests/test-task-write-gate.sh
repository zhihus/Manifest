#!/usr/bin/env bash
# test-task-write-gate.sh — regression suite for the Manifest Task Write Gate.
#
# Exercises the PreToolUse handler (task_write_gate.pl) and the Orchestrator
# capability issuer (capability.pl) directly, plus one end-to-end round trip
# through the real dispatcher and the deployed handler.
#
# Contract under test (current version — a practical agent-work-control
# mechanism, not an OS security boundary):
#   * Write/Edit are permitted only with a valid, session-bound capability;
#   * protected control state is denied even with a valid capability;
#   * Bash is denied while a task authorization is active, and allowed outside;
#   * read-only tools are never blocked;
#   * unconfirmed mutation-capable tools (Agent/Task, mcp__*) are denied while a
#     capability is active;
#   * every malformed/expired/tampered/mismatched state fails closed;
#   * lifecycle: issue only after lock confirmation; renew only after a
#     successful heartbeat; TTL never exceeds the remaining lock lifetime;
#     revocation on lock loss / completion / cancellation; fencing generation
#     change invalidates the previous capability.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
HANDLER=$ROOT/scripts/hook-dispatch/task_write_gate.pl
CAP=$ROOT/scripts/capability.pl
SYNC=$ROOT/scripts/hook-sync.pl
TMP=$(mktemp -d); trap 'chmod -R u+w "$TMP" 2>/dev/null || true; rm -rf "$TMP"' EXIT; fails=0

PROJ="$TMP/proj"
mkdir -p "$PROJ"

# run_gate PROJECT EVENT_JSON -> stdout in GATE_OUT, rc in GATE_RC
run_gate(){   # PROJECT EVENT_JSON
  GATE_OUT=$(printf '%s' "$2" | MANIFEST_TASK_WRITE_GATE_PROJECT="$1" perl "$HANDLER" 2>/dev/null)
  GATE_RC=$?
}
DENY='permissionDecision":"deny"'

t_allow(){   # LABEL PROJECT EVENT_JSON
  run_gate "$2" "$3"
  if [[ $GATE_RC -ne 0 ]]; then echo "FAIL $1: rc=$GATE_RC (want 0)"; fails=$((fails+1)); return; fi
  if [[ -n "$GATE_OUT" ]]; then echo "FAIL $1: expected allow (empty stdout), got [$GATE_OUT]"; fails=$((fails+1)); fi
}
t_deny(){    # LABEL PROJECT EVENT_JSON
  run_gate "$2" "$3"
  if [[ $GATE_RC -ne 0 ]]; then echo "FAIL $1: rc=$GATE_RC (want 0 protocol deny)"; fails=$((fails+1)); return; fi
  if [[ "$GATE_OUT" != *"$DENY"* ]]; then echo "FAIL $1: expected deny, got [$GATE_OUT]"; fails=$((fails+1)); fi
}

# t_deny_reason LABEL PROJECT EVENT_JSON REASON — deny must carry the given reason
t_deny_reason(){
  run_gate "$2" "$3"
  if [[ $GATE_RC -ne 0 ]]; then echo "FAIL $1: rc=$GATE_RC (want 0 protocol deny)"; fails=$((fails+1)); return; fi
  if [[ "$GATE_OUT" != *"$DENY"* || "$GATE_OUT" != *"$4"* ]]; then echo "FAIL $1: expected deny with reason [$4], got [$GATE_OUT]"; fails=$((fails+1)); fi
}

# issue PROJECT SESSION [extra args...] — valid lifecycle args by default
issue(){     # PROJECT SESSION [extra args...]
  local p="$1" s="$2"; shift 2
  local now=$(date +%s)
  local exp=$((now+3600))
  local acq=$((now-60))
  perl "$CAP" issue --project "$p" --session "$s" --task T-1 --owner orch --generation 1 \
    --lock-acquired-at "$acq" --lock-expires-at "$exp" --ttl 3000 "$@" >/dev/null
}

# lock_expires_at of the stored capability for the session (matches the sidecar)
cap_expiry(){  # PROJECT SESSION
  perl -MJSON::PP -e 'local $/; my $d = JSON::PP->new->decode(<STDIN>); print $d->{lock_expires_at}' \
    < "$1/.zcode/task-write-gate/caps/$2.json"
}

ev_write(){  # SESSION PATH
  printf '{"hookEventName":"PreToolUse","toolName":"Write","sessionId":"%s","toolInput":{"file_path":"%s","content":"x"}}' "$1" "$2"
}
ev_edit(){   # SESSION PATH
  printf '{"hookEventName":"PreToolUse","toolName":"Edit","sessionId":"%s","toolInput":{"file_path":"%s","old_string":"a","new_string":"b"}}' "$1" "$2"
}
ev_bash(){   # SESSION
  printf '{"hookEventName":"PreToolUse","toolName":"Bash","sessionId":"%s","toolInput":{"command":"echo hi"}}' "$1"
}
ev_tool(){   # TOOL SESSION
  printf '{"hookEventName":"PreToolUse","toolName":"%s","sessionId":"%s","toolInput":{}}' "$1" "$2"
}

# --- 1. no capability: write/edit denied, bash allowed, read allowed ---
t_deny  "no-cap write"    "$PROJ" "$(ev_write sess_NONE "$PROJ/a.txt")"
t_deny  "no-cap edit"     "$PROJ" "$(ev_edit  sess_NONE "$PROJ/a.txt")"
t_allow "no-cap bash"     "$PROJ" "$(ev_bash  sess_NONE)"
t_allow "no-cap read"     "$PROJ" "$(ev_tool Read sess_NONE)"
t_allow "no-cap glob"     "$PROJ" "$(ev_tool Glob sess_NONE)"

# --- 2. issue a capability: write/edit allowed, bash denied, read allowed ---
issue "$PROJ" sess_A
t_allow "cap write"       "$PROJ" "$(ev_write sess_A "$PROJ/src/main.c")"
t_allow "cap edit"        "$PROJ" "$(ev_edit  sess_A "$PROJ/src/main.c")"
t_deny  "cap bash"        "$PROJ" "$(ev_bash  sess_A)"
t_allow "cap read"        "$PROJ" "$(ev_tool Read sess_A)"
t_deny  "cap agent"       "$PROJ" "$(ev_tool Agent sess_A)"
t_deny  "cap task"        "$PROJ" "$(ev_tool Task sess_A)"
t_deny  "cap mcp"         "$PROJ" "$(ev_tool 'mcp__playwright__browser_click' sess_A)"

# --- 3. session mismatch: a capability for sess_A does not authorize sess_B ---
t_deny  "session mismatch" "$PROJ" "$(ev_write sess_B "$PROJ/a.txt")"

# --- 4. protected control state denied even with a valid capability ---
for p in .manifest/manifest.yaml .manifest/settings.yaml .zcode/config.json .zcode/hooks/manifest-hook-dispatch.pl .zcode/task-write-gate/key; do
  t_deny "protected $p" "$PROJ" "$(ev_write sess_A "$PROJ/$p")"
done

# --- 5. targetless write fails closed ---
t_deny "targetless write" "$PROJ" "$(printf '{"toolName":"Write","sessionId":"sess_A","toolInput":{"content":"x"}}')"

# --- 6. expired capability ---
PROJ_EXP="$TMP/exp"; mkdir -p "$PROJ_EXP"
perl "$CAP" issue --project "$PROJ_EXP" --session sess_E --task T-1 --owner orch --generation 1 \
  --lock-acquired-at 990 --lock-expires-at 1005 --now 1000 --ttl 5 >/dev/null
t_deny "expired cap" "$PROJ_EXP" "$(ev_write sess_E "$PROJ_EXP/a.txt")"

# --- 7. tampered capability (MAC mismatch) ---
PROJ_TAM="$TMP/tam"; mkdir -p "$PROJ_TAM"
issue "$PROJ_TAM" sess_T
perl -e 'my $f=$ARGV[0]; open my $h,"<",$f; local $/; my $t=<$h>; close $h; $t=~s/"task":"T-1"/"task":"T-9"/; open my $o,">",$f; print $o $t;' \
  "$PROJ_TAM/.zcode/task-write-gate/caps/sess_T.json"
t_deny "tampered mac" "$PROJ_TAM" "$(ev_write sess_T "$PROJ_TAM/a.txt")"

# --- 8. corrupted capability file ---
PROJ_COR="$TMP/cor"; mkdir -p "$PROJ_COR"
issue "$PROJ_COR" sess_C
printf 'not json at all' >"$PROJ_COR/.zcode/task-write-gate/caps/sess_C.json"
t_deny "corrupted cap" "$PROJ_COR" "$(ev_write sess_C "$PROJ_COR/a.txt")"

# --- 9. project mismatch: capability bound to projA cannot authorize projB ---
PROJ_A="$TMP/pA"; PROJ_B="$TMP/pB"; mkdir -p "$PROJ_A" "$PROJ_B"
issue "$PROJ_A" sess_P
mkdir -p "$PROJ_B/.zcode"
cp -R "$PROJ_A/.zcode/task-write-gate" "$PROJ_B/.zcode/task-write-gate"
t_deny "project mismatch" "$PROJ_B" "$(ev_write sess_P "$PROJ_B/a.txt")"

# --- 10. lock loss: revoke removes the capability ---
mkdir -p "$TMP/rev"
issue "$TMP/rev" sess_R
perl "$CAP" revoke --project "$TMP/rev" --session sess_R >/dev/null
t_deny "revoked (lock loss)" "$TMP/rev" "$(ev_write sess_R "$TMP/rev/a.txt")"

# --- 11. capability present but key missing -> fail closed ---
PROJ_NK="$TMP/nk"; mkdir -p "$PROJ_NK"
issue "$PROJ_NK" sess_K
rm -f "$PROJ_NK/.zcode/task-write-gate/key"
t_deny "no key" "$PROJ_NK" "$(ev_write sess_K "$PROJ_NK/a.txt")"

# --- 12. malformed event input is refused (non-zero) ---
if printf 'not-json' | MANIFEST_TASK_WRITE_GATE_PROJECT="$PROJ" perl "$HANDLER" >/dev/null 2>&1; then
  echo "FAIL malformed input accepted"; fails=$((fails+1))
fi

# --- 13. issuer status reflects lifecycle ---
st=$(perl "$CAP" status --project "$PROJ" --session sess_A)
echo "$st" | grep -q '"capability":"active"' || { echo "FAIL status active: $st"; fails=$((fails+1)); }
echo "$st" | grep -q '"key":"present"' || { echo "FAIL status key: $st"; fails=$((fails+1)); }
if echo "$st" | grep -qi '"mac"'; then echo "FAIL issuer leaked mac"; fails=$((fails+1)); fi

# --- 14. end-to-end through the deployed dispatcher + handler ---
E2E="$TMP/e2e"; mkdir -p "$E2E/.manifest"
cat >"$E2E/.manifest/manifest.yaml" <<'YAML'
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
        task_write_gate:
          enabled: true
          event: PreToolUse
          matcher: "Write|Edit|ApplyPatch|Bash|Agent|Task|mcp__.+"
          on_error: deny
          depends_on: [session/project_context]
YAML
out=$(perl "$SYNC" "$E2E/.manifest/manifest.yaml" "$E2E/.zcode/config.json") || { echo "FAIL e2e sync: $out"; fails=$((fails+1)); }
echo "$out" | grep -q '"added":\["session/project_context","write_guard/task_write_gate"\]' \
  || { echo "FAIL e2e sync added: $out"; fails=$((fails+1)); }
grep -q '"onError":"deny"' "$E2E/.zcode/config.json" || { echo "FAIL e2e onError missing"; fails=$((fails+1)); }
[[ -f "$E2E/.zcode/hooks/hook-dispatch/task_write_gate_lib.pl" ]] || { echo "FAIL e2e lib not deployed"; fails=$((fails+1)); }
[[ -f "$E2E/.zcode/hooks/hook-dispatch/task_write_gate.pl" ]] || { echo "FAIL e2e handler not deployed"; fails=$((fails+1)); }
issue "$E2E" sess_E2E
g_out=$(printf '%s' "$(ev_write sess_E2E "$E2E/a.txt")" | perl "$E2E/.zcode/hooks/manifest-hook-dispatch.pl" write_guard/task_write_gate 60000 2>/dev/null; echo "rc=$?")
echo "$g_out" | grep -q 'rc=0' || { echo "FAIL e2e dispatch rc: $g_out"; fails=$((fails+1)); }
if echo "$g_out" | grep -q "$DENY"; then echo "FAIL e2e valid write denied: $g_out"; fails=$((fails+1)); fi
b_out=$(printf '%s' "$(ev_bash sess_E2E)" | perl "$E2E/.zcode/hooks/manifest-hook-dispatch.pl" write_guard/task_write_gate 60000 2>/dev/null)
echo "$b_out" | grep -q "$DENY" || { echo "FAIL e2e bash not denied: $b_out"; fails=$((fails+1)); }

# --- 15. independent disable: disabling the hook removes only its entry ---
cat >"$E2E/.manifest/manifest.yaml" <<'YAML'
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
        task_write_gate:
          enabled: false
          event: PreToolUse
          matcher: "Write|Edit"
          depends_on: [session/project_context]
YAML
out=$(perl "$SYNC" "$E2E/.manifest/manifest.yaml" "$E2E/.zcode/config.json") || { echo "FAIL disable sync: $out"; fails=$((fails+1)); }
echo "$out" | grep -q '"removed":\["write_guard/task_write_gate"\]' || { echo "FAIL disable removed: $out"; fails=$((fails+1)); }
echo "$out" | grep -q '"unchanged":\["session/project_context"\]' || { echo "FAIL disable unrelated changed: $out"; fails=$((fails+1)); }
grep -q 'task_write_gate' "$E2E/.zcode/config.json" && { echo "FAIL disabled hook still registered"; fails=$((fails+1)); } || true

# --- 16. renewal after a successful heartbeat ---
PROJ_N1="$TMP/renew1"; mkdir -p "$PROJ_N1"
issue "$PROJ_N1" sess_N1
EXP=$(cap_expiry "$PROJ_N1" sess_N1)
NOW=$(date +%s)
rel=$(perl "$CAP" renew --project "$PROJ_N1" --session sess_N1 --generation 1 \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" --ttl 3000 2>&1) \
  && { echo "$rel" | grep -q '"command":"renew"' \
    || { echo "FAIL renew output: $rel"; fails=$((fails+1)); }; } \
  || { echo "FAIL renew: $rel"; fails=$((fails+1)); }
echo "$rel" | grep -q '"lock_confirmation":"heartbeat"' || { echo "FAIL renew confirmation: $rel"; fails=$((fails+1)); }
t_allow "renewed write" "$PROJ_N1" "$(ev_write sess_N1 "$PROJ_N1/a.txt")"
st=$(perl "$CAP" status --project "$PROJ_N1" --session sess_N1)
echo "$st" | grep -q '"task":"T-1"' || { echo "FAIL renew inherits task: $st"; fails=$((fails+1)); }
echo "$st" | grep -q '"lock_owner":"orch"' || { echo "FAIL renew inherits owner: $st"; fails=$((fails+1)); }

# --- 17. renewal rejected when the heartbeat fails or the identity changes ---
PROJ_N2="$TMP/renew2"; mkdir -p "$PROJ_N2"
issue "$PROJ_N2" sess_N2
EXP=$(cap_expiry "$PROJ_N2" sess_N2)
NOW=$(date +%s)
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 \
  --lock-expires-at "$EXP" 2>&1) && { echo "FAIL renew without heartbeat accepted"; fails=$((fails+1)); } || true
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 \
  --heartbeat-ok-at "$((NOW-30))" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL stale heartbeat accepted"; fails=$((fails+1)); } || true
echo "$REJ_OUT" | grep -q 'STALE_HEARTBEAT' || { echo "FAIL stale reason: $REJ_OUT"; fails=$((fails+1)); }
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 \
  --heartbeat-ok-at "$((NOW+3600))" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL future heartbeat accepted"; fails=$((fails+1)); } || true
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 \
  --heartbeat-ok-at "$((EXP+1))" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL beyond-expiry heartbeat accepted"; fails=$((fails+1)); } || true
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 9 \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL wrong generation accepted"; fails=$((fails+1)); } || true
echo "$REJ_OUT" | grep -qE "GENERATION_MISMATCH|INVALID_LOCK_STATE" || { echo "FAIL generation reason: $REJ_OUT"; fails=$((fails+1)); }
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 --task T-9 \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL task change accepted"; fails=$((fails+1)); } || true
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_N2" --session sess_N2 --generation 1 --owner other \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" --ttl 3000 2>&1) && { echo "FAIL owner change accepted"; fails=$((fails+1)); } || true
t_allow "cap still valid after rejected renewals" "$PROJ_N2" "$(ev_write sess_N2 "$PROJ_N2/a.txt")"

# --- 18. TTL is limited by the remaining lock lifetime ---
PROJ_TTL="$TMP/ttl"; mkdir -p "$PROJ_TTL"
NOW=$(date +%s); EXP=$((NOW+130))
REJ_OUT=$(perl "$CAP" issue --project "$PROJ_TTL" --session sess_T --task T-1 --owner orch --generation 1 \
  --lock-acquired-at "$((NOW-10))" --lock-expires-at "$EXP" --ttl 200 2>&1) \
  && { echo "FAIL issue ttl > remaining accepted"; fails=$((fails+1)); } || true
echo "$REJ_OUT" | grep -q 'LOCK_TTL_EXCEEDED' || { echo "FAIL ttl reason: $REJ_OUT"; fails=$((fails+1)); }
REJ_OUT=$(perl "$CAP" issue --project "$PROJ_TTL" --session sess_T2 --task T-1 --owner orch --generation 1 \
  --lock-acquired-at "$((NOW-10))" --lock-expires-at "$EXP" --ttl 120 2>&1) \
  && true || { echo "FAIL ttl == remaining rejected"; fails=$((fails+1)); }
PROJ_TTL2="$TMP/ttl2"; mkdir -p "$PROJ_TTL2"
NOW=$(date +%s); EXP=$((NOW+300))
perl "$CAP" issue --project "$PROJ_TTL2" --session sess_T2 --task T-1 --owner orch --generation 1 \
  --lock-acquired-at "$((NOW-10))" --lock-expires-at "$EXP" --ttl 290 >/dev/null
REJ_OUT=$(perl "$CAP" renew --project "$PROJ_TTL2" --session sess_T2 --generation 1 --ttl 400 \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" 2>&1) \
  && { echo "FAIL renew ttl > remaining accepted"; fails=$((fails+1)); } || true
echo "$REJ_OUT" | grep -q 'LOCK_TTL_EXCEEDED' || { echo "FAIL renew ttl reason: $REJ_OUT"; fails=$((fails+1)); }

# --- 19. revocation on completion / cancellation / heartbeat error / session end ---
for reason in lock-loss heartbeat-error task-terminal task-cancelled session-end; do
  P="$TMP/rev_$reason"; mkdir -p "$P"
  issue "$P" sess_V
  out=$(perl "$CAP" revoke --project "$P" --session sess_V --reason "$reason") \
    || { echo "FAIL revoke reason=$reason"; fails=$((fails+1)); continue; }
  echo "$out" | grep -q '"reason":"'"$reason"'"' || { echo "FAIL revoke echo=$reason"; fails=$((fails+1)); }
  echo "$out" | grep -q '"capability_removed":true' || { echo "FAIL revoke removed=$reason"; fails=$((fails+1)); }
  t_deny "revoked reason=$reason" "$P" "$(ev_write sess_V "$P/a.txt")"
done
P="$TMP/rev_bogus"; mkdir -p "$P"
issue "$P" sess_V
REJ_OUT=$(perl "$CAP" revoke --project "$P" --session sess_V --reason bogus 2>&1) \
  && { echo "FAIL bogus reason accepted"; fails=$((fails+1)); } || true

# --- 20. fencing generation change invalidates the old capability ---
PROJ_F="$TMP/fence"; mkdir -p "$PROJ_F"
issue "$PROJ_F" sess_F --generation 1
CAP_FILE="$PROJ_F/.zcode/task-write-gate/caps/sess_F.json"
OLD_CAP=$(mktemp); cp "$CAP_FILE" "$OLD_CAP"
NOW=$(date +%s); EXP=$((NOW+3600))
out=$(perl "$CAP" issue --project "$PROJ_F" --session sess_F --task T-1 --owner orch --generation 2 \
  --lock-acquired-at "$((NOW-5))" --lock-expires-at "$EXP" --ttl 3000) \
  || { echo "FAIL gen2 issue"; fails=$((fails+1)); }
echo "$out" | grep -q '"previous_capability_revoked":true' \
  || { echo "FAIL gen2 previous revocation: $out"; fails=$((fails+1)); }
cp "$OLD_CAP" "$CAP_FILE"
t_deny "stale gen-1 cap replayed" "$PROJ_F" "$(ev_write sess_F "$PROJ_F/a.txt")"
rm -f "$OLD_CAP"

# --- 21. symlinked storage fails closed ---
PROJ_SY="$TMP/sym"; mkdir -p "$PROJ_SY"
issue "$PROJ_SY" sess_SY
CAP_DIR="$PROJ_SY/.zcode/task-write-gate/caps"
STATE_DIR="$PROJ_SY/.zcode/task-write-gate/lock-state"
cp "$CAP_DIR/sess_SY.json" "$TMP/cap-backup.json"
ln -sf /dev/null "$CAP_DIR/sess_SY.json"
t_deny "symlinked capability" "$PROJ_SY" "$(ev_write sess_SY "$PROJ_SY/a.txt")"
cp "$TMP/cap-backup.json" "$CAP_DIR/sess_SY.json"
cp "$STATE_DIR/sess_SY.json" "$TMP/state-backup.json"
ln -sf /dev/null "$STATE_DIR/sess_SY.json"
t_deny "symlinked lock-state" "$PROJ_SY" "$(ev_write sess_SY "$PROJ_SY/a.txt")"
cp "$TMP/state-backup.json" "$STATE_DIR/sess_SY.json"
cp "$PROJ_SY/.zcode/task-write-gate/key" "$TMP/key-backup.txt"
ln -sf /dev/null "$PROJ_SY/.zcode/task-write-gate/key"
t_deny "symlinked key" "$PROJ_SY" "$(ev_write sess_SY "$PROJ_SY/a.txt")"
cp "$TMP/key-backup.txt" "$PROJ_SY/.zcode/task-write-gate/key"
rm -f "$TMP/cap-backup.json" "$TMP/state-backup.json" "$TMP/key-backup.txt"
rm -rf "$CAP_DIR"
mkdir -p "$TMP/elsewhere"
ln -s "$TMP/elsewhere" "$CAP_DIR"
t_deny "symlinked caps dir" "$PROJ_SY" "$(ev_write sess_SY "$PROJ_SY/a.txt")"
perl -e 'unlink $ARGV[0]' "$CAP_DIR"
mkdir -p "$CAP_DIR"
# --- 22. session path traversal is refused ---
for bad in "../evil" "a/b" "a\b" ".."; do
  REJ_OUT=$(perl "$CAP" issue --project "$TMP" --session "$bad" --task T-1 --generation 1 \
    --lock-acquired-at 1 --lock-expires-at 9999999999 2>&1) \
    && { echo "FAIL traversal session accepted: $bad"; fails=$((fails+1)); } || true
done
t_deny "traversal session denied" "$PROJ" "$(ev_write "../evil" "$PROJ/a.txt")"

# --- 23. safe atomic write: 0600 perms, no stray tmp files, replace on renew ---
PROJ_AW="$TMP/atomic"; mkdir -p "$PROJ_AW"
issue "$PROJ_AW" sess_AW
PERM=$(perl -e 'print sprintf("%o",(stat($ARGV[0]))[2] & 0777)' "$PROJ_AW/.zcode/task-write-gate/caps/sess_AW.json")
case "$OSTYPE" in
  msys*|cygwin*|mingw*) : ;;  # Git Bash/Windows: chmod(0600) is not enforced; skip strict check
  *) [[ "$PERM" == "600" ]] || { echo "FAIL capability perms: $PERM"; fails=$((fails+1)); } ;;
esac
STRAY=$(find "$PROJ_AW/.zcode/task-write-gate" -name '*.tmp*' -print -quit 2>/dev/null)
[[ -z "$STRAY" ]] || { echo "FAIL stray tmp file: $STRAY"; fails=$((fails+1)); }
OLD_DIGEST=$(perl -e 'local $/; open my $h,"<",$ARGV[0] or die; my $t=<$h>; close $h; print length $t' "$PROJ_AW/.zcode/task-write-gate/caps/sess_AW.json")
sleep 1
NOW=$(date +%s); EXP=$(cap_expiry "$PROJ_AW" sess_AW)
perl "$CAP" renew --project "$PROJ_AW" --session sess_AW --generation 1 \
  --heartbeat-ok-at "$(date +%s)" --lock-expires-at "$EXP" --ttl 3000 >/dev/null \
  || { echo "FAIL atomic renew"; fails=$((fails+1)); }
NEW_DIGEST=$(perl -e 'local $/; open my $h,"<",$ARGV[0] or die; my $t=<$h>; close $h; print length $t' "$PROJ_AW/.zcode/task-write-gate/caps/sess_AW.json")
[[ "$OLD_DIGEST" != "$NEW_DIGEST" ]] || { echo "FAIL capability not replaced on renew (length unchanged)"; fails=$((fails+1)); }

# --- 24. corrupted storage fails closed ---
PROJ_KC="$TMP/kc"; mkdir -p "$PROJ_KC"
issue "$PROJ_KC" sess_KC
printf 'garbage' >"$PROJ_KC/.zcode/task-write-gate/lock-state/sess_KC.json"
t_deny "corrupted lock-state" "$PROJ_KC" "$(ev_write sess_KC "$PROJ_KC/a.txt")"
PROJ_KK="$TMP/kk"; mkdir -p "$PROJ_KK"
issue "$PROJ_KK" sess_KK
printf 'not-hex-garbage!!' >"$PROJ_KK/.zcode/task-write-gate/key"
t_deny "corrupted key" "$PROJ_KK" "$(ev_write sess_KK "$PROJ_KK/a.txt")"

# --- 25. dependency unavailability: uneffective hook is not registered ---
DEP="$TMP/dep"; mkdir -p "$DEP/.manifest"
cat >"$DEP/.manifest/manifest.yaml" <<'YAML'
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
        task_write_gate:
          enabled: true
          event: PreToolUse
          matcher: "Write|Edit"
          on_error: deny
          depends_on: [session/project_context]
YAML
out=$(perl "$SYNC" "$DEP/.manifest/manifest.yaml" "$DEP/.zcode/config.json" 2>&1) || { echo "FAIL dep sync: $out"; fails=$((fails+1)); }
echo "$out" | grep -q '"added":\[\]' \
  || { echo "FAIL dependency-less hook must not be added: $out"; fails=$((fails+1)); }
grep -q 'task_write_gate' "$DEP/.zcode/config.json" 2>/dev/null \
  && { echo "FAIL uneffective hook still registered"; fails=$((fails+1)); } || true

# --- 26. writes inside the project are allowed; outside are denied ---
PROJ_INS="$TMP/inside"; mkdir -p "$PROJ_INS/src"
issue "$PROJ_INS" sess_INS
t_allow "inside existing dir" "$PROJ_INS" "$(ev_write sess_INS "$PROJ_INS/src/main.c")"
t_allow "inside project root" "$PROJ_INS" "$(ev_write sess_INS "$PROJ_INS/a.txt")"
OUTSIDE="$TMP/outside-secret.txt"
t_deny  "absolute path outside project" "$PROJ_INS" "$(ev_write sess_INS "$OUTSIDE")"
t_deny  ".. traversal outside project" "$PROJ_INS" "$(ev_write sess_INS "$PROJ_INS/../outside-secret.txt")"
t_deny  "nested .. traversal outside" "$PROJ_INS" "$(ev_write sess_INS "$PROJ_INS/sub/../../outside-secret.txt")"
mkdir -p "$TMP/inside2"
t_deny  "sibling project prefix" "$PROJ_INS" "$(ev_write sess_INS "$TMP/inside2/evil.txt")"
t_deny  "relative path outside project" "$PROJ_INS" "$(ev_write sess_INS "../outside-secret.txt")"

# --- 27. symlink components are denied ---
make_symlink(){  # LINK TARGET (file) or LINK DIR (dir)
  local link="$1" target="$2"
  case "$OSTYPE" in
    msys*|cygwin*|mingw*)
      # Windows: create junctions/symlinks via cmd's mklink (coreutils ln -s is
      # silently a no-op-copy on this platform). Paths with spaces are not
      # supported by the mklink path here; Temporary dir here has none.
      local wlink wtarget
      wlink=$(cygpath -w "$link"); wtarget=$(cygpath -w "$target")
      if [ -d "$target" ]; then
        cmd //c "mklink /J $wlink $wtarget" >/dev/null 2>&1
      else
        cmd //c "mklink $wlink $wtarget" >/dev/null 2>&1
      fi
      ;;
    *)
      ln -s "$target" "$link"
      ;;
  esac
  perl -e 'exit(-l $ARGV[0] ? 0 : 1)' "$link"
}

PROJ_SY2="$TMP/sym2"; mkdir -p "$PROJ_SY2"
issue "$PROJ_SY2" sess_SY2
mkdir -p "$TMP/elsewhere2"
echo data >"$TMP/elsewhere2/outside.txt"
make_symlink "$PROJ_SY2/link.txt" "$TMP/elsewhere2/outside.txt" \
  || { echo "FAIL: cannot create symlink for test (environment limitation?)"; fails=$((fails+1)); }
t_deny_reason "symlink to outside file" "$PROJ_SY2" "$(ev_write sess_SY2 "$PROJ_SY2/link.txt")" "symlink"
make_symlink "$PROJ_SY2/evil.yaml" "$TMP/elsewhere2/manifest.yaml" \
  || { echo "FAIL: cannot create symlink for test (environment limitation?)"; fails=$((fails+1)); }
t_deny_reason "symlink to outside manifest.yaml" "$PROJ_SY2" "$(ev_write sess_SY2 "$PROJ_SY2/evil.yaml")" "symlink"
mkdir -p "$PROJ_SY2/real"
make_symlink "$PROJ_SY2/link-dir" "$PROJ_SY2/real" \
  || { echo "FAIL: cannot create dir symlink for test (environment limitation?)"; fails=$((fails+1)); }
t_deny_reason "symlinked directory component" "$PROJ_SY2" "$(ev_write sess_SY2 "$PROJ_SY2/link-dir/file.txt")" "symlink"
t_allow "plain file inside project" "$PROJ_SY2" "$(ev_write sess_SY2 "$PROJ_SY2/real/plain.txt")"

# JSON-safe event builder (for paths with backslashes/special chars)
ev_write_json(){  # SESSION PATH
  perl -MJSON::PP -e 'print JSON::PP->new->canonical(1)->encode({hookEventName=>"PreToolUse",toolName=>"Write",sessionId=>$ARGV[0],toolInput=>{file_path=>$ARGV[1],content=>"x"}})' "$1" "$2"
}

# --- 28. Windows/Linux path-separator robustness ---
PROJ_SEP="$TMP/sep"; mkdir -p "$PROJ_SEP"
case "$OSTYPE" in
  msys*|cygwin*|mingw*)
    # Native paths with backslashes and drive letter (one consistent Windows notation)
    win_proj=$(cygpath -w "$PROJ_SEP")
    issue "$win_proj" sess_SEP
    t_deny "backslash absolute outside" "$win_proj" "$(ev_write_json sess_SEP "$win_proj\\..\\outside-sep.txt")"
    t_allow "backslash absolute inside" "$win_proj" "$(ev_write_json sess_SEP "$win_proj\\inside-sep.txt")"
    ;;
  *)
    issue "$PROJ_SEP" sess_SEP
    t_allow "forward slash inside" "$PROJ_SEP" "$(ev_write_json sess_SEP "$PROJ_SEP/inside-sep.txt")"
    ;;
esac

# --- 29. project root must itself be safe ---
# Normal root: allowed (explicit)
PROJ_OK="$TMP/okroot"; mkdir -p "$PROJ_OK"
issue "$PROJ_OK" sess_OK
t_allow "normal project root" "$PROJ_OK" "$(ev_write sess_OK "$PROJ_OK/a.txt")"

# Project root is a symlink/junction to another directory: deny
# (confirmed types: regular symlinks and junctions in the current Windows/MSYS environment)
REAL_LR="$TMP/realroot"; mkdir -p "$REAL_LR"
PROJ_LR="$TMP/linkroot"
make_symlink "$PROJ_LR" "$REAL_LR" \
  || { echo "FAIL: cannot create root symlink for test (environment limitation?)"; fails=$((fails+1)); }
issue "$PROJ_LR" sess_LR
t_deny_reason "symlinked project root" "$PROJ_LR" "$(ev_write sess_LR "$PROJ_LR/a.txt")" 'project_unsafe'

# A parent directory of the project is a symlink/junction: deny
PROJ_PS="$TMP/parent_link/realproj"
mkdir -p "$TMP/real_parent/realproj"
make_symlink "$TMP/parent_link" "$TMP/real_parent" \
  || { echo "FAIL: cannot create parent symlink for test (environment limitation?)"; fails=$((fails+1)); }
issue "$PROJ_PS" sess_PS
t_deny_reason "symlinked parent of project" "$PROJ_PS" "$(ev_write sess_PS "$PROJ_PS/a.txt")" 'project_unsafe'

if [[ $fails -eq 0 ]]; then echo "OK: all task-write-gate tests passed"; else echo "FAILED: $fails test(s) failed"; exit 1; fi
