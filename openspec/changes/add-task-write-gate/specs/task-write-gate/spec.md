# task-write-gate Specification

## Purpose
Require an explicit, current Todoing task authorization for ZCode project file mutations without disclosing Todoing lock credentials to hooks or role agents.

## ADDED Requirements

### Requirement: Explicit session-bound task authorization
The system MUST allow a project write only when the current ZCode session has exactly one valid capability issued by the Orchestrator after task approval and successful Todoing lock acquisition.
#### Scenario: Authorized write
- WHEN a supported mutation is requested in the bound project and capability is valid
- THEN the gate allows it unless the target is protected
#### Scenario: No authorization
- WHEN a write is requested without a capability bound to this session
- THEN the gate denies it with an actionable reason
#### Scenario: Ambiguous binding
- WHEN zero or multiple task authorizations are associated with the session
- THEN the gate denies and never auto-selects a task

### Requirement: Todoing credential isolation
The Orchestrator MUST remain the sole custodian of the Todoing lock token. Capability MUST contain no token or reusable Todoing credential. Dispatcher, handler, and role agents MUST NOT receive the token.
#### Scenario: Hook authorization
- WHEN the handler validates a capability
- THEN it uses only non-secret capability fields and does not call Todoing using a lock token
#### Scenario: Role agent isolation
- WHEN a role agent starts
- THEN neither lock token nor capability mutation authority is included in its input

### Requirement: Capability lifecycle follows lock lifecycle
The Orchestrator MUST issue capability only after approval and lock acquisition; expiry MUST NOT exceed known lock expiry. It MUST renew only after successful lock heartbeat and revoke on lock loss, task terminal state, cancellation, or session end.
#### Scenario: Failed heartbeat
- WHEN heartbeat fails or lock is lost
- THEN capability is revoked or becomes unusable no later than its existing expiry
#### Scenario: Task completion
- WHEN task becomes terminal
- THEN capability is revoked and subsequent writes are denied

### Requirement: Capability isolation and integrity
Capability MUST bind to canonical project identity and exact ZCode session ID and MUST carry a digital signature over canonical claims. The Orchestrator-only private signing key MUST be inaccessible to role agents and the handler; the handler MUST verify using a public key. Filesystem ACLs are defense-in-depth and MUST NOT be treated as sufficient isolation when processes share an OS account. Only Orchestrator may create, renew, or revoke valid capabilities.
#### Scenario: Cross-project/session reuse
- WHEN capability is used from another project or session
- THEN the gate denies
#### Scenario: Unsafe storage
- WHEN permissions cannot be established or state is a symlink/reparse point
- THEN validation fails closed

### Requirement: Fail-closed decision
The gate MUST deny when capability is missing, malformed, unsupported, expired, inaccessible, inconsistent, or cannot be safely validated. Its ZCode entry MUST set `onError: "deny"`.
#### Scenario: Runtime failure
- WHEN dispatcher/handler fails, times out, or emits malformed protocol output
- THEN ZCode denies the operation
#### Scenario: Expired capability
- WHEN capability expiry has passed
- THEN the gate denies

### Requirement: Mutation tool coverage
The gate MUST intercept every supported ZCode tool that can create, modify, overwrite, move, or delete project files. At minimum Write and Edit MUST be covered. Additional tools may be added only after their input schemas and target extraction are verified against the supported ZCode version.
#### Scenario: Read-only tool
- WHEN a read-only tool is invoked
- THEN it is not blocked by this gate
#### Scenario: Uncovered mutation tool
- WHEN a supported mutation tool is not covered by a verified contract
- THEN implementation MUST report the gap and MUST NOT claim complete write protection

### Requirement: Protected control state
The gate MUST deny writes to Manifest security/control files, capability state, Todoing lock state, and generated ZCode hook configuration even with a valid capability. It MUST compose with existing Manifest config write protection without weakening it.
#### Scenario: Protected target
- WHEN an authorized session attempts to modify protected control state
- THEN the gate denies

### Requirement: Independent hook configuration
The hook MUST have an explicit boolean enabled switch independent of other hooks. For new projects that explicitly enable/migrate Manifest hook configuration, the write_guard group and task_write_gate MUST be enabled by default. Existing explicit settings MUST be preserved; projects without hooks MUST NOT be silently migrated.
#### Scenario: Independent disable
- WHEN user disables Task Write Gate
- THEN only its effective registration is disabled and unrelated settings remain unchanged
#### Scenario: Explicit setup default
- WHEN new project initializes or explicitly migrates hook configuration without overriding this setting
- THEN group and hook are enabled

### Requirement: Dependency and ordering
Task Write Gate MUST declare dependency on session/project_context. Synchronizer MUST register it only when dependency is effective. Dependency MUST NOT be treated as proof SessionStart executed successfully.
#### Scenario: Dependency disabled
- WHEN project_context is ineffective
- THEN Task Write Gate is not registered and synchronizer reports the dependency

### Requirement: Preserve project and ZCode configuration
Implementation MUST use explicit migration, preserve existing Manifest values/checksum, foreign ZCode hooks and unrelated configuration, and respect existing global hooks.enabled:false. It MUST NOT modify AGENTS.md or context files.
#### Scenario: Project without hooks
- WHEN init/update runs on a valid project without hooks
- THEN no settings are silently added and existing config/checksum remain unchanged

### Requirement: Cross-platform verification
Implementation MUST include Windows and Linux automated tests for capability lifecycle, session/project binding, permissions, expiry, lock loss, protected paths, tool payload parsing, protocol output, and fail-closed behavior. It MUST be verified in supported installed ZCode, including Trust, /reload, authorized allow, and unauthorized deny.
#### Scenario: Runtime verification blocked
- WHEN installed-ZCode GUI verification cannot be performed
- THEN change remains unverified and MUST NOT be marked complete
