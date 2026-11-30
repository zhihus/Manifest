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
7. **Subagent execution gate.** A PreToolUse guard denies command-execution tools in subagent context. It uses the documented event identity field only after confirming the exact runtime values. If the role context cannot be distinguished reliably, the guard denies the ambiguous command call; it does not assume the caller is the Orchestrator.
8. **Protected paths.** Role agents cannot read or mutate .todoing, lock-token/runtime state, .manifest security state, .zcode/config.json, .zcode/agents, hook catalogs, dispatchers, or authorization handlers. The guard composes with Task Write Gate and existing Manifest config protection.
9. **No secrets in role context.** The Orchestrator never passes lock tokens, API credentials, capability signing authority, or paths to secret material in prompts, environment variables, files, or tool arguments.
10. **Fail closed.** Missing profile, unknown role ID, unrestricted tool inheritance, unknown tool name, malformed dispatch payload, unavailable identity, or guard error prevents role dispatch or denies the affected tool call.
11. **Runtime scope.** The control applies to ZCode-mediated subagent calls. It does not claim to stop the user, another local process, or an agent operating outside the guarded ZCode session. Strong same-user process isolation is a separate security boundary and must not be implied.
12. **No unrelated global changes.** Do not rewrite user-level ZCode settings. Workspace role definitions and hook registrations are installed only through explicit Manifest setup, preserve foreign entries, and are not silently overwritten.

## Interaction with Task Write Gate

Task Write Gate controls whether project file mutations are authorized for the current task/session. This change controls which tools and resources a role agent may access. Neither control substitutes for the other. The Todoing lock token remains exclusively with the Main Orchestrator; role agents do not receive a capability-signing key or Todoing API credentials.

## Required runtime discovery

Before implementation, record the installed ZCode version and verify:
- actual Agent/Task tool names and dispatch input schema;
- exact names of all command/process execution tools;
- exact subagent identity values exposed as agent_type in hook input;
- effective tool inheritance for custom roles, built-in general-purpose, and Explore;
- whether PreToolUse can reliably deny dispatch and command tools in subagent context.

If any mandatory control cannot be enforced, do not claim the boundary is secured. Disable role dispatch for the affected profile or return for an architecture decision.

## Verification

Use a harmless test Todoing executable shim and an isolated fixture store. Attempt direct CLI invocation, alternate executable paths, shell wrappers, scripting runtimes, MCP tool access, protected-path reads/writes, and unrestricted subagent dispatch. Every role-agent attempt must be denied before the Todoing process or store is reached. Confirm that the Main Orchestrator can still perform the normal Todoing lifecycle.
