# Tasks: enforce-todoing-role-access

## 1. Runtime contract

- [ ] FR 1.1 inspect installed ZCode tool and subagent contracts
  Record ZCode version, Agent/Task dispatch schema, command-tool names, subagent identity values, and effective tool inheritance.
  Stop: evidence is captured for every field used by the enforcement design.

- [ ] FR 1.2 define and validate least-privilege role profiles
  Specify each Manifest role's exact allowed tools; exclude command execution and unreviewed MCP tools.
  Stop: every role profile has a mechanically checkable allowlist and no unrestricted inheritance.

## 2. Enforcement

- [ ] FR 2.1 deploy custom role profiles
  Install named custom ZCode subagents without overwriting foreign/user-level profiles; preserve existing settings.
  Stop: every Manifest role dispatch resolves to an approved profile.

- [ ] FR 2.2 enforce subagent dispatch allowlist
  Add a PreToolUse guard for Agent/Task dispatch and deny built-in general-purpose or unknown profiles.
  Stop: negative tests prove unrestricted dispatch is rejected.

- [ ] FR 2.3 deny role command execution and protected-path access
  Deny all verified command/process tools in role context and deny access to Todoing, lock state, Manifest security state, hook config, and role definitions.
  Stop: every discovered tool/path route is covered by a tested deny rule.

- [ ] FR 2.4 preserve Orchestrator access
  Verify the primary session can still resolve the pinned Todoing binary and complete the normal API lifecycle.
  Stop: positive Orchestrator acceptance passes without exposing credentials to roles.

## 3. Security verification

- [ ] FR 3.1 add adversarial role-agent tests
  Test direct CLI, absolute executable path, shell wrappers, scripting runtimes, MCP access, protected path reads/writes, malformed dispatch, and guard failure.
  Stop: every role-agent attempt is denied before Todoing or protected state is reached.

- [ ] FR 3.2 verify installed ZCode behavior
  Test Trust, /reload, approved custom roles, blocked general-purpose dispatch, and role command denial in the installed runtime.
  Stop: evidence includes runtime version, hook logs, and positive/negative outcomes.

- [ ] FR 3.3 document the same-user boundary
  State exactly what ZCode-mediated enforcement covers and when separate OS isolation is required.
  Stop: no documentation claims protection against arbitrary same-user processes.
