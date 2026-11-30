# Design: Todoing Role-Agent Access Boundary

## Threat model

A role agent is untrusted with respect to Todoing state and credentials. It may follow its prompt incorrectly or deliberately attempt direct access. Protected assets are the Todoing executable/API, .todoing store, lock token, Orchestrator-only runtime state, ZCode role definitions, and hook configuration.

This design enforces the boundary for actions mediated by the supported ZCode runtime. It does not claim OS-level isolation against an independently launched process running as the same user outside ZCode. If that stronger threat is required, a separate OS identity or sandbox is necessary.

## Decisions

1. **Main Orchestrator only.** Only the primary session may resolve or invoke the Todoing binary, send Todoing API requests, acquire/heartbeat/recover/release locks, or access lock tokens.
2. **Custom roles only.** Manifest workflow roles use named custom ZCode subagents with explicit allowlists. Do not dispatch the built-in general-purpose subagent because it inherits every tool. The built-in read-only Explore agent may be used only for read/search work if the runtime confirms its effective tool set.
3. **No command execution in roles.** Role profiles exclude Bash, shell, terminal, process execution, scripting, and every equivalent command-running tool. The Main Orchestrator runs tests and commands. If a role requires execution, it returns a command proposal; the Orchestrator reviews and runs it.
4. **No implicit MCP access.** Custom allowlists include no MCP tools unless separately reviewed. Todoing API tools, shell bridges, filesystem/database connectors, and arbitrary command runners are forbidden for role agents.
5. **Least-privilege profiles.** Analyst, Architect, Planner, Reviewer, Implementer, Tester, and Documenter receive only the minimum read/search/edit tools required for their deliverable. Implementer/Documenter may receive Write/Edit; Tester and Reviewer are read-only. Exact tool names are discovered from the installed ZCode version and tested; names are not guessed.
6. **Dispatch gate.** A PreToolUse guard validates every Agent/Task dispatch against an explicit allowlist of Manifest role IDs and rejects unrestricted/built-in profiles. It validates the actual ZCode dispatch payload schema before implementation.
7. **Subagent execution gate.** A PreToolUse guard denies command-execution tools in subagent context and is configured with onError: deny. It uses the documented event identity field only after confirming the exact runtime values. If the role context cannot be distinguished reliably, the guard denies the ambiguous command call; it does not assume the caller is the Orchestrator.
8. **Protected paths.** Role agents cannot read or mutate .todoing, lock-token/runtime state, .manifest security state, .zcode/config.json, .zcode/agents, hook catalogs, dispatchers, or authorization handlers. Path checks use canonicalized paths and reject symlink/reparse escapes. The guard composes with Task Write Gate and existing Manifest config protection.
9. **No secrets in role context.** The Orchestrator never passes lock tokens, API credentials, capability-signing authority, or paths to secret material in prompts, environment variables, files, or tool arguments.
10. **No delegated API authority.** A role agent may report a proposed Todoing operation as analysis output, but the Orchestrator never forwards a raw request or command. It independently checks user approval, task identity, current status, lock ownership, and lifecycle preconditions before constructing any Todoing request.
11. **Fail closed.** Missing profile, unknown role ID, unrestricted tool inheritance, unknown tool name, malformed dispatch payload, unavailable identity, or guard error prevents role dispatch or denies the affected tool call.
12. **Runtime scope.** The control applies to ZCode-mediated subagent calls. It does not claim to stop the user, another local process, or an agent operating outside the guarded ZCode session. Strong same-user process isolation is a separate security boundary and must not be implied.
13. **No unrelated global changes.** Do not rewrite user-level ZCode settings. Workspace role definitions are stored under .zcode/agents/ and are installed only through explicit Manifest setup. Installation is additive, preserves foreign profiles, and stops on a name collision; it never edits ~/.zcode/agents/.

## Role profile policy

Workspace profile templates are stored in skills/manifest-init/templates/zcode/agents/ and installed into the connected project's .zcode/agents/ directory.

| Role | Allowed capability | Explicitly excluded |
|---|---|---|
| Analyst | Read, search, web research | Write, Edit, command execution, MCP |
| Architect | Read, search, web research | Write, Edit, command execution, MCP |
| Planner | Read, search | Write, Edit, command execution, MCP |
| Implementer | Read, search, Write, Edit | Command execution, terminal, process, MCP |
| Tester | Read, search | Write, Edit, command execution, MCP |
| Reviewer | Read, search | Write, Edit, command execution, MCP |
| Documenter | Read, search, Write, Edit | Command execution, terminal, process, MCP |

The exact ZCode tool identifiers are resolved against the installed version before templates are emitted. If the required tool cannot be identified safely, the profile is not installed.

## Interaction with Task Write Gate

Task Write Gate controls whether project file mutations are authorized for the current task/session. This change controls which tools and resources a role agent may access. Neither control substitutes for the other. The Todoing lock token remains exclusively with the Main Orchestrator; role agents do not receive a capability-signing key or Todoing API credentials. All role-agent file mutations remain subject to Task Write Gate and protected-path guards.

## Required runtime discovery

Before implementation, record the installed ZCode version and verify:
- actual Agent/Task tool names and dispatch input schema;
- exact names of all command/process execution tools;
- exact subagent identity values exposed as agent_type in hook input;
- effective tool inheritance for custom roles, built-in general-purpose, and Explore;
- whether PreToolUse can reliably deny dispatch and command tools in subagent context;
- exact tool identifiers for the role allowlists.

If any mandatory control cannot be enforced, do not claim the boundary is secured. Disable role dispatch for the affected profile or return for an architecture decision.

## Verification

Use a harmless test Todoing executable shim and an isolated fixture store. Attempt direct CLI invocation, alternate executable paths, shell wrappers, scripting runtimes, MCP tool access, protected-path reads/writes, unrestricted subagent dispatch, and delegated API requests. Every role-agent attempt must be denied before the Todoing process or store is reached. Confirm that the Main Orchestrator can still perform the normal Todoing lifecycle.
