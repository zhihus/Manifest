# Design: Task Write Gate

## Delivery gates

The change is split into two strictly ordered phases:

- **2.1 Architecture blocker resolution:** prove the mutation boundary and issuer isolation described below. This phase changes specifications and records evidence/decisions only. It MUST NOT implement the production hook or capability runtime.
- **2.2 Implementation:** begins only after the user accepts the Phase 2.1 architecture and its evidence. Implementation MUST follow the accepted design without weakening its guarantees.

## Decisions

1. Implement a Manifest-owned native ZCode `PreToolUse` handler, stable ID `write_guard/task_write_gate`, using the existing dispatcher and catalog.
2. Declare dependency on `session/project_context`. This is a configuration dependency only; it does not prove that SessionStart executed successfully.
3. Keep group and hook switches independent. For new projects that explicitly enable/migrate Manifest hook configuration, enable the write_guard group and task_write_gate by default. Preserve all explicit existing values. Do not silently migrate projects without a hooks section.
4. The Orchestrator remains the sole custodian of Todoing `lock_token`. Dispatcher, handler, role agents, hook config, capability records, and broker IPC payloads MUST never receive or persist it.
5. After task approval and successful Todoing lock acquisition, the trusted Orchestrator requests a short-lived local capability for exactly one project and ZCode session.
6. Capability claims: protocol version, stable project identity, exact ZCode session ID, Todoing task ID, lock owner ID, fencing generation, issued-at and expiry timestamps. Claims are signed. No token, API key, credential, or reusable secret is included.
7. **Issuer isolation is an OS security boundary, not a process-layout convention.** The signing key and capability-issuance operation MUST be held by a broker/service running under a distinct OS principal (or a proven equivalent OS-backed isolation facility). The role-agent and ZCode hook execution identities MUST lack read, write, and invoke access to signing authority. A child process, private file, ACL, or named pipe owned by the same OS identity as untrusted agents is NOT sufficient.
8. The trusted Orchestrator authenticates to the broker using OS-enforced caller identity and a narrowly scoped IPC contract. The broker accepts issue/renew/revoke requests only from that identity. It MUST validate the request schema and project/session/task binding and accept lock-state assertions only from the authenticated Orchestrator; it MUST NOT claim to independently verify Todoing lock ownership because it does not possess the lock token. It MUST NOT accept arbitrary signing requests from role-agent-controlled input. The handler receives only the public verification key and signed capability claims; it cannot ask the broker to sign.
9. Broker lifecycle SHOULD be short-lived and managed by the Orchestrator for the active task/session; no always-running daemon or scheduled task is required. If the OS cannot reliably launch, authenticate, protect, and terminate this broker under a distinct principal on both supported platforms, Phase 2.1 is blocked pending user architecture decision. Do not silently fall back to same-user ACLs.
10. Use the stable session identifier from the supported ZCode event contract. Verify the exact field against official docs and installed runtime before implementation. Missing or mismatched identity denies. Never infer identity from CWD, environment alone, or a user-editable task ID.
11. Capability expiry MUST NOT exceed the Todoing lock expiry known to the Orchestrator. Renew only after successful lock heartbeat. Revoke on lock loss, failed heartbeat, task completion/cancellation, or session end. Hook does not call Todoing and receives no lock token.
12. The verifier validates capability schema, signature, canonical project identity, exact session ID, expiry, and protected target on every mutation. It also validates the capability file's ownership/permissions and rejects symlinks/reparse points/path escapes where supported.
13. **Mutation-route completeness:** enumerate every supported ZCode tool that can create, modify, overwrite, move, or delete project files, including tools that execute commands or code. Verify each tool's actual event name, payload schema, matcher behavior, and target extraction against the supported ZCode version. Write/Edit coverage alone is insufficient.
14. **Terminal bypass closure:** arbitrary shell/terminal/code-execution tools MUST NOT be available as an unguarded route while a task capability is active. The accepted architecture MUST choose and test one of:
    - an OS-enforced workspace write boundary applied to the ZCode task process and all descendants, such that only authorized writes can cross it; or
    - fail-closed denial of every terminal/code-execution tool capable of arbitrary filesystem mutation for the duration of the authorization.
    
    The second option may reduce shell functionality but is secure and deterministic. Do not attempt to infer safety from regexes, command allowlists, or partial shell parsing. Read-only shell commands are not exempt unless the runtime provides a separately verified, non-bypassable read-only execution mode.
15. If ZCode exposes a mutation-capable tool that cannot be matched or reliably classified, deny that tool while authorization is active. Do not claim complete write protection while any mutation route remains unguarded.
16. First version authorizes project writes at task level; it does not claim semantic file-scope enforcement or a task-specific file allowlist.
17. Even with valid capability, deny writes to Manifest security/control files, capability/broker state, Todoing lock state, generated ZCode hook configuration, and other protected runtime/configuration files. Compose with `manifest_config_write_guard`; never weaken it.
18. Never auto-select a task by recency, title, or global active-task lookup. The Orchestrator explicitly binds exactly one approved task to the session. No capability means deny.
19. Each ZCode session has a separate capability. A second session cannot reuse another session's capability. Existing Manifest single-active-task policy remains independently enforced.
20. Capability writes use same-directory temporary files, restrictive permissions before writing content, schema validation, and atomic replacement. Reject symlinks/reparse points and path escapes where supported. Never log capability contents.
21. Diagnostics may record decision, reason code, task ID, session ID, and fencing generation; never tokens, credentials, full file contents, or sensitive tool input.
22. Preserve foreign ZCode hooks, unrelated configuration, existing global `hooks.enabled: false`, Manifest config/checksum, and existing explicit settings. Require Trust and new session or `/reload`.
23. If exact session identity, complete mutation-route control, or OS-enforced issuer isolation cannot be demonstrated on a supported platform, stop. Do not weaken the gate or mark Phase 2.1 complete.

## Authorization flow

1. User approves a Todoing task.
2. Orchestrator acquires the task lock and retains its token privately.
3. Orchestrator authenticates to the isolated broker and requests a capability for the exact project/session/task.
4. Broker validates the authorized caller and request, then signs short-lived claims. It never receives or stores the Todoing lock token.
5. ZCode invokes PreToolUse; dispatcher routes supported mutation tools to task_write_gate.
6. Gate validates event/tool coverage, input schema, project/session binding, signature, permissions/expiry, and protected target.
7. Valid capability plus permitted target: allow. Any failed check: deny.
8. Terminal/code-execution tools are denied unless the accepted OS-level write boundary makes their filesystem mutations non-bypassably subject to the same authorization.
9. Orchestrator renews capability only after successful Todoing heartbeat; revokes it on lock loss, terminal task state, cancellation, or session end.

## Phase 2.1 evidence required

- Supported ZCode version and authoritative event/tool contract references.
- Runtime traces proving exact session identity and each mutation-capable tool's event name, payload, matcher, and behavior.
- Explicit list of covered tools and denied tools; no unexplained gaps.
- A Windows and Linux trust-boundary design showing distinct OS identities, broker launch/authentication, IPC ACLs, signing-key custody, and role-agent denial.
- Negative tests proving role agents and the hook handler cannot read the private key, invoke signing, or alter broker state.
- Demonstration that a same-OS-identity process cannot impersonate the Orchestrator.
- If terminal execution remains enabled, adversarial tests proving OS-level write enforcement applies to shell descendants and indirect writes. Otherwise, tests proving every relevant terminal/code-execution tool is denied.
- A documented fallback/stop decision for any unsupported platform or ZCode tool contract.

## Implementation constraints

- Verify exact ZCode session-ID field, event schema, tool names, matcher semantics, and payloads; do not guess.
- Specify canonical project identity and path normalization for Windows drive paths, UNC paths, Linux paths, symlinks, and reparse points.
- Define broker protocol, caller authentication, OS-principal setup, key storage, signature algorithm, canonical serialization, rotation, and failure behavior.
- Define capability issue/renew/revoke without exposing Todoing token to broker, handler, or role agents.
- Capability serialization, broker ACLs, IPC, and process lifecycle MUST be tested on supported Windows and Linux environments.
