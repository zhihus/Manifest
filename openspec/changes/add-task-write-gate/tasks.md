# Tasks: Task Write Gate

## 0. Phase 2.1 — Architecture blocker resolution (specification/evidence only)
- [ ] 0.1 Verify the supported ZCode version and authoritative PreToolUse contract: exact session identity field, event names, matcher semantics, and payload schemas.
- [ ] 0.2 Inventory every supported mutation-capable tool, including Write/Edit, move/delete tools, terminal/shell, and code execution; record verified coverage or explicit denial for each.
- [ ] 0.3 Choose terminal bypass closure: prove an OS-enforced write boundary for the ZCode process tree, or specify fail-closed denial of all arbitrary terminal/code-execution tools during an active authorization. Do not use partial command parsing as a security control.
- [ ] 0.4 Design the issuer broker under a distinct OS principal (or prove an equivalent OS-backed isolation mechanism) for Windows and Linux. Define launch, caller authentication, IPC permissions, signing-key custody, and shutdown.
- [ ] 0.5 Prove role agents and the hook handler cannot access signing authority, invoke capability signing, impersonate the Orchestrator, or modify broker state. Same-OS-identity process separation and ACL-only isolation do not satisfy this task.
- [ ] 0.6 Verify exact ZCode session identity is available to the gate and cannot be supplied or overridden by role-agent-controlled input.
- [ ] 0.7 Define canonical project identity/path handling, capability claims/signature, revocation/expiry behavior, protected paths, and broker protocol.
- [ ] 0.8 Add adversarial evidence for terminal bypass and issuer impersonation on Windows/Linux. If either boundary cannot be demonstrated, stop and request an architecture decision; do not begin implementation.
- [ ] 0.9 Update proposal/design/spec acceptance criteria with the selected evidence-backed architecture. Obtain explicit user acceptance of Phase 2.1 before Phase 2.2.

## 1. Phase 2.2 — Hook configuration and deployment
- [ ] 1.1 Add write_guard/task_write_gate to production catalog and implement handler.
- [ ] 1.2 Add explicit defaults and migration while preserving existing user values.
- [ ] 1.3 Add dependency on session/project_context and test effective activation.
- [ ] 1.4 Integrate handler deployment and dispatcher resolution into install/update/sync on Windows/Linux.
- [ ] 1.5 Preserve foreign ZCode entries, global switch, Manifest config/checksum, and unrelated files.

## 2. Phase 2.2 — Authorization runtime
- [ ] 2.1 Implement the accepted isolated broker and Orchestrator-only issue/renew/revoke interface.
- [ ] 2.2 Issue capability only after approval and successful Todoing lock acquisition.
- [ ] 2.3 Implement restrictive storage and atomic issue/renew/revoke.
- [ ] 2.4 Validate project, exact session, task, owner, fencing generation, signature, and expiry.
- [ ] 2.5 Implement protected-target denial and verified tool-payload extraction for every covered mutation tool.
- [ ] 2.6 Enforce the accepted terminal/code-execution restriction or OS-level write boundary.
- [ ] 2.7 Configure explicit allow/deny protocol and onError: deny; every error path denies.
- [ ] 2.8 Ensure role agents cannot access lock tokens, signing authority, broker mutation operations, or capability mutation operations.

## 3. Phase 2.2 — Verification
- [ ] 3.1 Test valid, absent, malformed, expired, stale, cross-session, and cross-project capabilities.
- [ ] 3.2 Test heartbeat success/failure, lock loss, terminal task, cancellation, and session end.
- [ ] 3.3 Test broker isolation, caller authentication, key custody, IPC permissions, and attempted Orchestrator impersonation on Windows/Linux.
- [ ] 3.4 Test ACLs, symlink/reparse rejection, atomic replacement, and path normalization on Windows/Linux.
- [ ] 3.5 Test every supported mutation tool, terminal/code-execution denial or sandbox enforcement, protected files, malformed input, timeout, and protocol failures.
- [ ] 3.6 Run Windows/Linux CI and OpenSpec validation.
- [ ] 3.7 Verify installed ZCode: Trust, /reload, authorized write allowed, no-capability write denied, protected target denied, and terminal bypass denied or OS-contained.
- [ ] 3.8 Update architecture/user docs and record runtime version/evidence.

## 4. Acceptance
- [ ] 4.1 Phase 2.1 architecture and evidence explicitly accepted before implementation.
- [ ] 4.2 Every requirement has executable tests and evidence.
- [ ] 4.3 No lock token or reusable credential appears in capability files, hook input, broker payloads, logs, or role-agent context.
- [ ] 4.4 No AGENTS.md, context-file, unrelated-project, or GitHub Release changes.
