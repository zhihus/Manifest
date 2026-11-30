# Tasks: Task Write Gate

## 1. Runtime contract and threat model
- [ ] 1.1 Verify exact ZCode session identity fields and Write/Edit payload schemas using official docs and installed runtime.
- [ ] 1.2 Enumerate all supported file-mutating tools and verify matcher coverage; document gaps.
- [ ] 1.3 Define canonical project identity and path normalization for Windows, UNC, Linux, symlinks, and reparse points.
- [ ] 1.4 Define capability format, location, ACL/ownership model, atomic lifecycle, and threat model.
- [ ] 1.5 Define Orchestrator-only issue/renew/revoke interface without exposing Todoing token.

## 2. Hook configuration and deployment
- [ ] 2.1 Add write_guard/task_write_gate to production catalog and implement handler.
- [ ] 2.2 Add explicit defaults and migration while preserving existing user values.
- [ ] 2.3 Add dependency on session/project_context and test effective activation.
- [ ] 2.4 Integrate handler deployment and dispatcher resolution into install/update/sync on Windows/Linux.
- [ ] 2.5 Preserve foreign ZCode entries, global switch, Manifest config/checksum, and unrelated files.

## 3. Authorization runtime
- [ ] 3.1 Issue capability only after approval and successful Todoing lock acquisition.
- [ ] 3.2 Implement restrictive storage and atomic issue/renew/revoke.
- [ ] 3.3 Validate project, session, task, owner, fencing generation, and expiry.
- [ ] 3.4 Implement protected-target denial and verified tool-payload extraction.
- [ ] 3.5 Configure explicit allow/deny protocol and onError: deny; every error path denies.
- [ ] 3.6 Ensure role agents cannot access lock tokens or capability mutation operations.

## 4. Verification
- [ ] 4.1 Test valid, absent, malformed, expired, stale, cross-session, and cross-project capabilities.
- [ ] 4.2 Test heartbeat success/failure, lock loss, terminal task, cancellation, and session end.
- [ ] 4.3 Test ACLs, symlink/reparse rejection, atomic replacement, and path normalization on Windows/Linux.
- [ ] 4.4 Test protected files, Write/Edit allow/deny, malformed input, timeout, and protocol failures.
- [ ] 4.5 Run full Windows/Linux CI and OpenSpec validation.
- [ ] 4.6 Verify installed ZCode: Trust, /reload, authorized write allowed, no-capability write denied, protected target denied.
- [ ] 4.7 Update architecture/user docs and record runtime version/evidence.

## 5. Acceptance
- [ ] 5.1 Every requirement has executable tests and evidence.
- [ ] 5.2 No lock token or reusable credential appears in capability files, hook input, logs, or role-agent context.
- [ ] 5.3 No AGENTS.md, context-file, unrelated-project, or GitHub Release changes.
