# todoing-role-access Specification

## ADDED Requirements

### Requirement: Orchestrator-exclusive Todoing access

Only the Main Orchestrator may invoke the Todoing CLI/API or access Todoing lock operations and credentials. Role agents MUST NOT receive lock tokens, reusable credentials, capability-signing authority, or direct Todoing access.

#### Scenario: Role agent requests Todoing operation
- GIVEN a role agent is executing a Manifest task
- WHEN it attempts to invoke Todoing or access the Todoing store
- THEN the runtime denies the attempt before the Todoing process or store is reached

#### Scenario: Main Orchestrator performs API operation
- GIVEN the Main Orchestrator owns the current task
- WHEN it invokes a required Todoing API operation
- THEN the operation proceeds using Orchestrator-held credentials only

### Requirement: Least-privilege role profiles

Every Manifest role agent MUST use a named custom ZCode subagent profile with an explicit allowlist. Role profiles MUST NOT inherit all tools, command execution, arbitrary process execution, or unreviewed MCP tools. The built-in unrestricted general-purpose subagent MUST NOT be used for Manifest role work.

#### Scenario: Approved role dispatch
- GIVEN a role ID exists in the approved profile registry and its effective tools match the reviewed allowlist
- WHEN the Orchestrator dispatches that role
- THEN the runtime permits the dispatch

#### Scenario: Unrestricted role dispatch
- GIVEN a dispatch targets an unknown, built-in unrestricted, or all-tools profile
- WHEN the dispatch gate evaluates it
- THEN the runtime denies the dispatch

### Requirement: Command execution is unavailable to role agents

Role agents MUST NOT have access to Bash, shell, terminal, process execution, scripting runtimes, or equivalent command-running tools. Test and build commands are executed by the Main Orchestrator after reviewing the role agent's proposed commands.

#### Scenario: Role attempts command execution
- GIVEN a role agent attempts to use any command-execution tool
- WHEN PreToolUse evaluates the call
- THEN the call is denied before execution

### Requirement: Protected Todoing and control state

Role agents MUST NOT read or modify the Todoing store, lock state, Orchestrator runtime secrets, Manifest security configuration, ZCode hook configuration, or role-profile definitions. The guard MUST cover every supported read/write tool capable of accessing these paths and MUST reject canonical-path escapes through symlinks or reparse points.

#### Scenario: Protected store access
- GIVEN a role agent requests read or write access to .todoing or lock state
- WHEN the path guard evaluates the request
- THEN access is denied

#### Scenario: Hook/profile tampering
- GIVEN a role agent attempts to modify the dispatcher, hook catalog, hook configuration, or role definitions
- WHEN the path guard evaluates the request
- THEN the operation is denied

### Requirement: Dispatch and caller identity verification

The system MUST validate the subagent dispatch schema, approved role ID, effective tool allowlist, and caller identity using fields verified against the installed ZCode runtime. Unknown or ambiguous identity MUST fail closed.

#### Scenario: Unknown caller identity
- GIVEN a hook event lacks a trustworthy role identity
- WHEN a role-only command or protected-path operation is evaluated
- THEN the operation is denied

#### Scenario: Malformed dispatch
- GIVEN a dispatch payload is malformed or its role cannot be identified
- WHEN the dispatch gate evaluates it
- THEN the dispatch is denied

### Requirement: Orchestrator validates delegated requests

Role-agent output MUST be treated as untrusted advice, not as authorization to perform Todoing operations. The Orchestrator MUST independently validate user approval, task identity, current state, lock ownership, and operation preconditions before constructing a Todoing request.

#### Scenario: Role proposes task cancellation
- GIVEN a role agent recommends cancelling a task
- WHEN the Orchestrator processes the recommendation
- THEN it does not call task.cancel without explicit user confirmation

#### Scenario: Role proposes task mutation
- GIVEN a role agent returns a Todoing command or raw API payload
- WHEN the Orchestrator considers the proposed operation
- THEN it discards the raw request and constructs a new request only if the workflow contract permits it

### Requirement: Workspace profile installation preserves settings

Manifest MUST install role profiles only into the workspace-level .zcode/agents/ directory and only through explicit setup. It MUST NOT modify user-level subagent definitions or overwrite foreign workspace profiles. A profile name collision MUST stop installation and require an explicit resolution.

#### Scenario: Existing foreign profile
- GIVEN a workspace already contains a profile with the target name
- WHEN Manifest installs role profiles
- THEN it preserves the existing profile and reports the collision

#### Scenario: User-level profile preservation
- GIVEN user-level subagent definitions exist
- WHEN Manifest installs workspace profiles
- THEN user-level definitions remain unchanged

### Requirement: Fail-closed enforcement

Missing or invalid role profiles, unknown tools, unrestricted inheritance, unavailable hooks, malformed protocol output, timeout, or guard failure MUST prevent role dispatch or deny the affected operation. The relevant PreToolUse hooks MUST set onError to deny. Instructions and actor_id MUST NOT be treated as technical enforcement.

#### Scenario: Guard failure
- GIVEN the enforcement hook times out or returns invalid output
- WHEN a protected operation is attempted
- THEN ZCode denies the operation

### Requirement: Scope and security claims

The system MUST document that enforcement covers ZCode-mediated role-agent activity only. It MUST NOT claim OS-level isolation against arbitrary processes running under the same user identity. If the required threat model includes such processes, implementation MUST stop until a separate OS-level boundary is approved.

#### Scenario: Same-user process outside ZCode
- GIVEN an independent process runs as the same OS user outside the guarded ZCode session
- WHEN it accesses the Todoing executable or store
- THEN this feature makes no claim to block it and reports the separate OS-isolation requirement
