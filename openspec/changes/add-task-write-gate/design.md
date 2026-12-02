# Design: Task Write Gate

## Purpose and positioning
This version is a **practical mechanism for controlling the agent's standard operations**
under a cooperative workflow. It is not an OS-level security boundary and does not defend
against a process that deliberately bypasses OS restrictions with the same OS rights. See
"Future security hardening" for the deferred hardening stage.

## Decisions

1. Implement a Manifest-owned native ZCode `PreToolUse` handler, stable ID
   `write_guard/task_write_gate`, using the existing dispatcher and catalog.
2. Declare dependency on `session/project_context`. This is a configuration dependency only;
   it does not prove that SessionStart executed successfully.
3. Keep group and hook switches independent. For new projects that explicitly enable/migrate
   Manifest hook configuration, enable the `write_guard` group and `task_write_gate` by
   default. Preserve all explicit existing values. Do not silently migrate projects without a
   hooks section.
4. The Orchestrator remains the sole custodian of the Todoing `lock_token`. Dispatcher,
   handler, role agents, hook config, and capability records MUST never receive or persist it.
5. After task approval and successful Todoing lock acquisition, the Orchestrator issues a
   short-lived local capability for exactly one project, one ZCode session, and one task.
6. Capability claims: protocol version, stable project identity, exact ZCode session ID,
   Todoing task ID, lock owner ID, fencing generation, issued-at and expiry timestamps, plus
   an integrity value (signature/MAC). No token, API key, credential, or reusable lock secret.
7. **Capability integrity is cooperative, not an isolation boundary.** The Orchestrator signs
   the claims with a local key. The signature makes the capability tamper-evident within the
   cooperative workflow; it does NOT isolate the key or the issuance operation from processes
   running with the same OS rights. Deferring this to a distinct OS principal is a future
   hardening item and MUST NOT be claimed as implemented.
8. Use the stable session identifier from the supported ZCode event contract (`sessionId`,
   with `session_id` alias). Missing or mismatched identity denies. Never infer identity from
   CWD, environment alone, or a user-editable task ID.
9. Capability expiry MUST NOT exceed the Todoing lock expiry known to the Orchestrator. Renew
   only after successful lock heartbeat. Revoke on lock loss, failed heartbeat, task
   completion/cancellation, or session end. The hook does not call Todoing and receives no
   lock token.
10. On every mutation, the verifier validates capability schema, integrity value, canonical
    project identity, exact session ID, expiry, and protected target. It also validates the
    capability file's ownership/permissions and rejects symlinks/reparse points/path escapes
    where supported. Missing, malformed, unsupported, stale, inaccessible, or ambiguous state
    denies.
11. **Standard mutation control.** `Write` and `Edit` are permitted only with a valid
    capability (and a permitted target). Terminal/code-execution (`Bash`) is **denied** for
    the duration of an active task authorization. Do not infer command safety from regexes,
    command allowlists, or partial shell parsing. Read-only operations (e.g. `Read`, `Grep`,
    `Glob`) are unaffected.
12. **Unconfirmed tools.** For any ZCode tool whose mutation coverage and payload schema are
    not empirically verified against the supported ZCode version (for example MCP tools and
    nested subagent tool calls), do not claim protection and do not allow it to bypass the
    policy. Deny such a tool while a task authorization is active unless its read-only nature
    is verified.
13. Even with a valid capability, deny writes to Manifest security/control files, capability
    state, Todoing lock state, generated ZCode hook configuration, and other protected
    runtime/configuration files. Compose with `manifest_config_write_guard`; never weaken it.
14. Never auto-select a task by recency, title, or global active-task lookup. The Orchestrator
    binds exactly one approved task to the session. No capability means deny.
15. Each ZCode session has a separate capability. A second session cannot reuse another
    session's capability.
16. Capability writes use same-directory temporary files, restrictive permissions before
    writing content, schema validation, and atomic replacement. Reject symlinks/reparse points
    and path escapes where supported. Never log capability contents.
17. Diagnostics may record decision, reason code, task ID, session ID, and fencing generation;
    never tokens, credentials, full file contents, or sensitive tool input.
18. Preserve foreign ZCode hooks, unrelated configuration, existing global `hooks.enabled:
    false`, Manifest config/checksum, and existing explicit settings. Require Trust and a new
    session (or a supported reload) to apply configuration changes.
19. **Explicit limitation.** This version does not protect against a process running with the
    same OS rights that deliberately removes the restriction, reads the local signing key,
    invokes issuance, or impersonates the Orchestrator. Filesystem ACLs are defense-in-depth,
    not the authorization proof.
20. Stop implementation only if the supported ZCode runtime cannot provide a trustworthy
    session identifier.

## Authorization flow
1. User approves a Todoing task.
2. Orchestrator acquires the task lock and retains its token privately.
3. Orchestrator issues a short-lived, signed capability bound to the exact project/session/task.
4. ZCode invokes PreToolUse; dispatcher routes supported tools to `task_write_gate`.
5. Gate validates input schema, project/session binding, capability integrity, permissions,
   expiry, and protected target.
6. Valid capability + permitted target + `Write`/`Edit`: allow. Any failed check: deny.
7. `Bash` (terminal/code-execution) and unverified mutation tools: deny while authorization is
   active. Read-only tools: allow.
8. Orchestrator renews the capability only after a successful Todoing heartbeat and revokes it
   on lock loss, terminal task state, cancellation, or session end.

## Boundaries and limitations
- This version is not an OS security boundary (decision 19).
- Bash is denied wholesale during active authorization; command safety is not inferred by
  parsing (accepted trade-off, decision 11).
- Coverage of MCP tools and nested subagent tool calls is not claimed until verified
  (decision 12).

## Future security hardening (deferred — not part of this version)
The following are recorded as a potential next hardening stage and MUST NOT be treated as
implemented or guaranteed:
1. OS-enforced write restriction for ZCode and all descendant processes.
2. A distinct OS principal for the capability signing broker, with OS-enforced caller
   authentication and restrictive IPC.
3. Protection of the signing key from role agents and the handler.
4. Complete, verified coverage of subagents and MCP operations.
5. Verification on standalone Windows and Linux environments (not WSL).
6. Protection against deliberate circumvention of OS restrictions with the same OS rights.

## Implementation constraints
- Verify the exact ZCode session-ID field, event schema, tool names, matcher semantics, and
  payloads against the supported ZCode version; do not guess.
- Specify canonical project identity and path normalization for Windows drive paths, UNC
  paths, Linux paths, symlinks, and reparse points.
- Define capability claims, integrity value, key storage, revocation/expiry behavior, and the
  protected-path list.
- Define capability issue/renew/revoke without exposing the Todoing token to the handler or
  role agents.
- Capability serialization and permissions MUST be tested on supported Windows and Linux.
