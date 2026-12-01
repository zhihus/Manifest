# Hook-protocol fixtures (FR 3.1)

Protocol-level test fixtures for **blocking `PreToolUse` handlers**. They
encode the ZCode blocking-hook contract so that `test-hook-protocol.sh` can
verify the *contract representation* in the generated `.zcode/config.json`
and in the fixtures themselves — without a real ZCode runtime.

Contract source: <https://zcode.z.ai/en/docs/hooks>

These are **not** production policy handlers. Hook policy handlers are a
separate catalog and must not be shipped without an approved policy contract
(see `openspec/changes/configure-zcode-hook-groups/design.md`, "Runtime
boundaries"). The deliverable here is fixtures + a test, not a runnable
handler.

## Fixtures

| File | Encodes |
|------|---------|
| `blocking-entry.json` | The exact generated `.zcode/config.json` process-runner entry for a blocking `PreToolUse` hook: `type: "process"`, the project-local dispatcher `command` (`${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch`, or the `.cmd` form on Windows, carried as the `__DISPATCHER_CMD__` placeholder and substituted by the test for the host OS), the dedicated hook-ID argument (`write_guard/manifest_config_write_guard`), `enabled: true`, and `onError: "deny"`. Ownership is carried by the dispatcher command basename plus the hook-ID argument — there are no custom ZCode metadata fields. The test compares the entry produced by `hook-sync.pl` to this fixture by canonical-JSON equality. |
| `deny-output.json` | The explicit deny output protocol shape: the JSON a hook writes to `stdout` (`hookSpecificOutput.permissionDecision: "deny"` with `hookEventName: "PreToolUse"`), plus the equivalent exit-code-2 form and the `deny > ask > allow` precedence rule. |
| `timeout.json` | The timeout case: default `60000` ms, `timeoutMs` winning over `timeout`, and the two `onError` outcomes — `allow` lets the operation proceed with a diagnostic, `deny` rejects the tool call as if exit code 2 occurred. |
| `malformed-output.json` | The malformed-output case: non-JSON is ignored and never enters the model context; only valid JSON starting with `{` after leading whitespace is parsed; unknown fields are ignored; a wrong field type or mismatched event name marks the current hook failed without affecting later hooks. |

Each contract fixture carries a top-level `contract` field (what it encodes)
and a `source` field (the ZCode contract URL). `blocking-entry.json` is the
raw expected entry and therefore carries no `contract` field — this README is
its header.