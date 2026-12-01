# Task Write Gate

## Summary
Add a blocking ZCode PreToolUse gate that permits project file mutations only when the current ZCode session has explicit authorization for one approved, locked Todoing task. The gate must cover every mutation route, including terminal execution, and must rely on an enforceable trust boundary for authorization issuance.

## Motivation
A Write/Edit-only hook can be bypassed through shell commands or another file-mutating tool. A signed capability is also not trustworthy if role agents can access the signing key or impersonate the issuer. Both gaps must be resolved before implementation.

## Scope
- Add production handler `write_guard/task_write_gate` to the Manifest hook catalog.
- Depend on `session/project_context`.
- Bind authorization to one project, one exact ZCode session, and one approved Todoing task.
- Keep the Todoing lock token exclusively inside the Orchestrator.
- Enforce authorization across all supported file-mutation routes, including terminal/shell tools.
- Issue and verify authorization across a demonstrable OS-enforced trust boundary.
- Integrate defaults, validation, synchronization, installation/update, documentation, Windows/Linux tests, and installed-ZCode verification.

## Delivery phases

### Phase 2.1 — Architecture blocker resolution
Resolve and prove both blockers before implementation:
1. **Mutation-route bypass:** establish complete coverage of all supported ZCode mutation tools. Arbitrary shell/terminal execution MUST NOT remain an unguarded write route. Do not rely on regexes, command-name heuristics, or incomplete shell parsing as a security boundary. Either enforce a tested OS-level write boundary for the ZCode task process, or deny terminal/code-execution tools for the lifetime of the Task Write Gate authorization.
2. **Issuer/capability isolation:** place capability issuance and signing authority behind an OS-enforced boundary unavailable to role agents and the hook handler. A separate process under the same OS identity is not sufficient. Use a distinct OS principal with restrictive IPC and key permissions, or another demonstrably equivalent OS-backed isolation mechanism. If the supported Windows/Linux environments cannot provide this, stop and request an explicit architecture decision.

Phase 2.1 ends with an amended, evidence-backed architecture and acceptance criteria. No production handler, capability runtime, or deployment implementation may begin before this gate is accepted.

### Phase 2.2 — Implementation
Implement only the architecture accepted in Phase 2.1. Complete cross-platform automated tests and installed-ZCode runtime verification.

## Non-goals
- Replacing Todoing task lifecycle or lock protocol.
- Giving hooks or role agents the Todoing lock token.
- Treating shell-command parsing as proof that a command is read-only.
- Semantic review or task-specific file allowlisting in this first version.
- Changes to AGENTS.md or context files.

## Acceptance
Do not mark complete until:
- Phase 2.1 has evidence for complete mutation-route enforcement and issuer isolation.
- Missing, stale, invalid, or unverifiable authorization fails closed.
- Independent configuration and existing configuration preservation are demonstrated.
- Windows/Linux automated tests pass.
- Installed ZCode Trust, reload, authorized operation, and unauthorized denial are verified.
