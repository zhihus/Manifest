# Tasks: Task Write Gate

Scope of this version: a practical mechanism that controls the agent's standard operations
(`Write`/`Edit` gated by a session-bound task authorization; `Bash` denied during active
authorization). It is not an OS-level security boundary. See the "Future security hardening"
section at the end for deferred work.

## 1. Hook configuration and deployment
- [ ] 1.1 Add `write_guard/task_write_gate` to the production catalog and implement the handler.
- [ ] 1.2 Add explicit defaults and migration while preserving existing user values.
- [ ] 1.3 Add dependency on `session/project_context` and test effective activation.
- [ ] 1.4 Integrate handler deployment and dispatcher resolution into install/update/sync on
  Windows/Linux.
- [ ] 1.5 Preserve foreign ZCode entries, the global switch, Manifest config/checksum, and
  unrelated files.

## 2. Authorization runtime
- [ ] 2.1 Issue a capability only after approval and successful Todoing lock acquisition;
  keep the Todoing lock token exclusively in the Orchestrator.
- [ ] 2.2 Implement restrictive capability storage and atomic issue/renew/revoke.
- [ ] 2.3 Validate canonical project identity, exact ZCode session ID, task ID, lock owner,
  fencing generation, integrity value, and expiry.
- [ ] 2.4 Implement protected-target denial and verified payload extraction for `Write`/`Edit`.
- [ ] 2.5 Deny `Bash` (terminal/code-execution) for the duration of an active task
  authorization. Do not infer command safety from regexes or partial parsing.
- [ ] 2.6 Deny unverified mutation-capable tools during active authorization; do not claim
  coverage that is not empirically verified.
- [ ] 2.7 Configure an explicit allow/deny protocol and `onError: "deny"`; every error path
  denies.
- [ ] 2.8 Ensure role agents cannot access the lock token or capability mutation operations.

## 3. Verification
- [ ] 3.1 Test valid, absent, malformed, expired, stale, cross-session, and cross-project
  capabilities.
- [ ] 3.2 Test heartbeat success/failure, lock loss, terminal task, cancellation, and session end.
- [ ] 3.3 Test ACLs, symlink/reparse rejection, atomic replacement, and path normalization on
  Windows/Linux.
- [ ] 3.4 Test `Write`/`Edit` allow/deny, `Bash` denial during active authorization, protected
  files, malformed input, timeout, and protocol failures.
- [ ] 3.5 Run Windows/Linux CI and OpenSpec validation.
- [ ] 3.6 Verify installed ZCode: Trust, authorized write allowed, no-capability write denied,
  protected target denied, and `Bash` denied while authorization is active.
- [ ] 3.7 Update architecture/user docs and record the runtime version/evidence.

## 4. Acceptance (current version)
- [ ] 4.1 Every requirement has executable tests and evidence.
- [ ] 4.2 No lock token or reusable credential appears in capability files, hook input, logs,
  or role-agent context.
- [ ] 4.3 Documentation states that this version is not an OS-level security boundary.
- [ ] 4.4 No AGENTS.md, context-file, unrelated-project, or GitHub Release changes.

## 5. Future security hardening (deferred — do NOT start in this version)
Recorded for a later stage. These are not implemented and MUST NOT be marked complete or
claimed as guaranteed. Do not begin these tasks in this version.
- [ ] 5.1 OS-enforced write restriction for ZCode and all descendant processes.
- [ ] 5.2 A distinct OS principal for the capability signing broker with OS-enforced caller
  authentication and restrictive IPC.
- [ ] 5.3 Protection of the signing key from role agents and the handler.
- [ ] 5.4 Complete, runtime-verified coverage of subagents and MCP operations.
- [ ] 5.5 Verification on standalone Windows and Linux (not WSL).
- [ ] 5.6 Protection against deliberate circumvention of OS restrictions with the same OS rights.

## 6. Historical evidence
- Phase 2.1 local verification: `openspec/changes/add-task-write-gate/evidence/phase-2.1-local-verification.md`.
  Kept as historical evidence; its experiment results are not rewritten.
