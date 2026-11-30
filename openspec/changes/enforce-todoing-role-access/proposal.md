# Proposal: Enforce Todoing Role-Agent Access Boundary

## Why

Manifest currently states that only the Main Orchestrator may call Todoing and hold the task lock token. That rule is not technically enforced. ZCode's built-in general-purpose subagent inherits every tool, while custom subagents support explicit tool allowlists. A role agent with command execution can invoke the Todoing CLI directly even when its prompt forbids it.

## What Changes

- Establish explicit ZCode custom-subagent profiles with least-privilege tool allowlists.
- Exclude command execution, Todoing access, and unapproved MCP tools from role agents.
- Prevent dispatch of unrestricted built-in subagents for Manifest workflow tasks.
- Add a fail-closed PreToolUse guard for subagent dispatch, command execution, and protected Todoing/control paths.
- Keep Todoing CLI access and lock-token custody exclusively in the Main Orchestrator.
- Verify actual ZCode tool names, subagent payloads, and hook identity fields before implementation.

## Capabilities

### Added

- Enforced role-agent tool boundary for Todoing.
- Auditable least-privilege subagent profiles.
- Negative tests proving role agents cannot invoke Todoing or access its store.
