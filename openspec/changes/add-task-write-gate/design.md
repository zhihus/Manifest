# Design: Task Write Gate

## Decisions

1. Implement a Manifest-owned native ZCode `PreToolUse` handler, stable ID `write_guard/task_write_gate`, using the existing dispatcher and catalog.
2. Declare dependency on `session/project_context`. This is a configuration dependency only; it does not prove that SessionStart executed successfully.
3. Keep group and hook switches independent. For new projects that explicitly enable/migrate Manifest hook configuration, enable the write_guard group and task_write_gate by default. Preserve all explicit existing values. Do not silently migrate projects without a hooks section.
4. The Orchestrator remains the sole custodian of Todoing `lock_token`. Dispatcher, handler, role agents, hook config, and capability records MUST never receive or persist it.
5. After task approval and successful Todoing lock acquisition, the Orchestrator issues a short-lived local capability bound to exactly one project and ZCode session.
6. Capability logical fields: protocol version, stable project identity, exact ZCode session ID, Todoing task ID, lock owner ID, fencing generation, issued-at and expiry timestamps, and digital signature. No token, API key, credential, or reusable secret.
7. Capability creation, renewal, and revocation are Orchestrator-only. Store outside version control in Manifest runtime state with restrictive owner-only permissions/ACL. Handler is read-only. Role agents cannot mutate it. If this boundary cannot be enforced, deny writes.
8. Filesystem ACLs alone are insufficient when Orchestrator and role agents share an OS account. Each capability MUST carry a digital signature over canonical claims. The Orchestrator-only private signing key MUST be inaccessible to role agents and the handler; the handler verifies with a public key. ACLs are defense-in-depth, not the authorization proof. Select and test a cross-platform signature implementation before coding; if unavailable without weakening this boundary, stop for an architectural decision.
9. Use the stable session identifier from the supported ZCode event contract. Verify the exact field against official docs and installed runtime before implementation. Missing or mismatched identity denies. Never infer identity from CWD, environment alone, or a user-editable task ID.
10. Capability expiry MUST NOT exceed the Todoing lock expiry known to the Orchestrator. Renew only after successful lock heartbeat. Revoke on lock loss, failed heartbeat, task completion/cancellation, or session end. Hook does not call Todoing and receives no lock token.
11. On every mutation, validate capability schema, canonical project identity, exact session ID, expiry, filesystem ownership/permissions, and protected target path. Missing, malformed, unsupported, stale, inaccessible, or ambiguous state denies.
12. Intercept all supported file-mutating ZCode tools. At minimum Write and Edit. Add move/delete/other tools only after verifying their schemas and target extraction against the supported ZCode version. Read-only operations are unaffected. Do not claim complete protection while any supported mutation tool remains uncovered.
13. First version authorizes project writes at task level; it does not claim semantic file-scope enforcement or a task-specific file allowlist.
14. Even with valid capability, deny writes to Manifest security/control files, capability state, Todoing lock state, generated ZCode hook configuration, and other protected runtime/configuration files. Compose with `manifest_config_write_guard`; never weaken it.
15. Never auto-select a task by recency, title, or global active-task lookup. The Orchestrator explicitly binds exactly one approved task to the session. No capability means deny.
16. Each ZCode session has a separate capability. A second session cannot reuse another session's capability. Existing Manifest single-active-task policy remains independently enforced.
17. Capability writes use same-directory temporary files, restrictive permissions before writing content, schema validation, and atomic replacement. Reject symlinks/reparse points and path escapes where supported. Never log capability contents.
18. Diagnostics may record decision, reason code, task ID, session ID, and fencing generation; never tokens, credentials, full file contents, or sensitive tool input.
19. No daemon or scheduled task. Orchestrator manages capability lifecycle during normal task/lock operations.
20. Preserve foreign ZCode hooks, unrelated configuration, existing global `hooks.enabled: false`, Manifest config/checksum, and existing explicit settings. Require Trust and new session or `/reload`.
21. If supported ZCode runtime cannot provide trustworthy session identity or the platform cannot protect capability custody from role agents, stop implementation and return for an architectural decision. Do not weaken the gate.

## Authorization flow

1. User approves a Todoing task.
2. Orchestrator acquires the task lock and retains its token privately.
3. Orchestrator creates the session-bound capability.
4. ZCode invokes PreToolUse; dispatcher routes to task_write_gate.
5. Handler validates input, project/session binding, capability integrity/permissions/expiry, and protected target.
6. Valid capability plus permitted target: allow. Any failed check: deny.
7. Orchestrator renews capability only after successful Todoing heartbeat; revokes it on lock loss, terminal task state, cancellation, or session end.

## Implementation constraints

- Verify exact ZCode session-ID field and Write/Edit input schema; do not guess.
- Specify canonical path extraction for Windows drive paths, UNC paths, Linux paths, relative paths, symlinks, and reparse points.
- Define an Orchestrator-only issue/renew/revoke interface that never exposes the Todoing token to the handler or role agents.
- Define canonical claim serialization, signature algorithm/key storage, verifier implementation, key rotation, and signature-failure behavior. Do not treat same-account ACLs as isolation from role agents.
- Capability serialization and ACL implementation must be tested on supported Windows and Linux environments.
