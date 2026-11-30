# Task Write Gate

## Summary
Add a blocking ZCode PreToolUse hook that permits project file mutations only when the current ZCode session has an explicit, valid authorization for one active Todoing task.

## Motivation
Project writes must be tied to an approved task without exposing Todoing lock credentials to hooks or role agents.

## Scope
- Add production handler `write_guard/task_write_gate` to the Manifest hook catalog.
- Depend on `session/project_context`.
- Use a short-lived session-bound capability issued by the Orchestrator after task approval and lock acquisition.
- Deny writes when authorization is missing, stale, inconsistent, or cannot be verified.
- Integrate defaults, validation, synchronization, installation/update, documentation, Windows/Linux tests, and installed-ZCode verification.

## Non-goals
- Replacing Todoing task lifecycle or lock protocol.
- Giving hooks or role agents the Todoing lock token.
- Semantic review or task-specific file allowlisting in this first version.
- Changes to AGENTS.md or context files.

## Acceptance
Do not mark complete until capability custody, fail-closed behavior, independent configuration, cross-platform tests, and installed-ZCode Trust/`/reload` runtime verification are demonstrated.