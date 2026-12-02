# Task Write Gate

## Summary
Add a blocking ZCode PreToolUse gate that constrains the agent's normal file-mutation
operations. `Write`/`Edit` are permitted only when the current ZCode session holds a valid
authorization bound to one approved Todoing task; terminal/code-execution (`Bash`) is denied
while a task authorization is active. This version is a **practical agent-work-control
mechanism**, not an OS-level security boundary.

## Motivation
Uncontrolled project writes are hard to tie to an approved task, and a Write/Edit-only check
can be bypassed through shell commands. A first useful result only needs to control the
agent's standard operations and remove obvious bypasses, without paying the cost of OS-level
process isolation (separate OS accounts, system sandboxes, a separate signing broker).

## Status of this version
This version is a practical mechanism for controlling the agent's standard behavior under the
assumption of a cooperative workflow. It is **not** a protection against a process that
deliberately bypasses OS-level restrictions while running with the same OS rights. Such
protection is deferred to future security hardening and MUST NOT be claimed as implemented.

## Scope (current version)
- Add production handler `write_guard/task_write_gate` to the Manifest hook catalog.
- Control `Write` and `Edit` through ZCode Hooks (PreToolUse, fail-closed).
- Permit a write only with an authorization bound to one project, one exact ZCode session,
  and one approved Todoing task.
- Deny `Bash` (terminal/code-execution) for the duration of an active task authorization.
  Do not attempt to judge command safety with regular expressions or partial parsing.
- Deny unauthorized operations.
- Deny on any validation error, missing state, or ambiguity.
- Keep the Todoing lock token exclusively inside the Orchestrator.
- Integrate defaults, validation, synchronization, installation/update, documentation,
  Windows/Linux tests, and installed-ZCode verification.

## Non-goals (current version)
- OS-level sandbox and separate OS accounts per agent.
- A separate OS-principal signing broker.
- Guaranteed protection against a process deliberately bypassing OS restrictions with the
  same OS rights.
- Full protection of remote/MCP operations.
- Guaranteed coverage of nested subagent tool calls, until it is empirically confirmed.

For tools whose coverage is not confirmed, do not claim protection and do not let them bypass
the authorization policy.

## Future security hardening
Deferred requirements for a later hardening stage. They are NOT part of the current version
and MUST NOT be marked complete or treated as implemented:
1. OS-enforced write restriction for ZCode and all descendant processes.
2. A distinct OS principal for the capability signing broker.
3. Protection of the signing key from role agents.
4. Complete coverage of subagents and MCP operations.
5. Verification on standalone Windows and Linux (not WSL).
6. Protection against deliberate circumvention of OS restrictions.

## Acceptance
Do not mark complete until, for the current version:
- Write/Edit authorization binding (project/session/task) is enforced and fails closed.
- Bash is denied during an active task authorization.
- Unauthorized, missing, stale, invalid, or unverifiable authorization fails closed.
- Independent configuration and preservation of existing configuration are demonstrated.
- Windows/Linux automated tests pass.
- Installed ZCode Trust and authorized/unauthorized behavior are verified.
