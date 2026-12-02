# task-write-gate Specification

## Purpose
Constrain the agent's standard ZCode file-mutation operations: permit `Write`/`Edit` only with
an explicit authorization bound to one project, one ZCode session, and one approved Todoing
task; deny terminal/code-execution while a task authorization is active; and never disclose
the Todoing lock token to hooks or role agents. This version is a practical agent-work-control
mechanism, not an OS-level security boundary.

## ADDED Requirements

### Requirement: Explicit session-bound task authorization
The system MUST allow a `Write`/`Edit` only when the current ZCode session has exactly one
valid capability bound to one approved Todoing task.
#### Scenario: Authorized write
- WHEN Write/Edit is requested in the bound project and the capability is valid
- THEN the gate allows it unless the target is protected
#### Scenario: No authorization
- WHEN a write is requested without a capability bound to this session
- THEN the gate denies it with an actionable reason
#### Scenario: Ambiguous binding
- WHEN zero or multiple task authorizations are associated with the session
- THEN the gate denies and never auto-selects a task

### Requirement: Todoing credential isolation
The Orchestrator MUST remain the sole custodian of the Todoing lock token. The capability MUST
contain no token or reusable Todoing credential. Dispatcher, handler, and role agents MUST NOT
receive the token.
#### Scenario: Hook authorization
- WHEN the handler validates a capability
- THEN it uses only non-secret capability fields and does not call Todoing using a lock token
#### Scenario: Role agent isolation
- WHEN a role agent starts
- THEN neither the lock token nor capability mutation authority is included in its input

### Requirement: Capability lifecycle follows lock lifecycle
The Orchestrator MUST issue a capability only after task approval and lock acquisition; expiry
MUST NOT exceed known lock expiry. It MUST renew only after a successful lock heartbeat and
revoke on lock loss, task terminal state, cancellation, or session end.
#### Scenario: Failed heartbeat
- WHEN the heartbeat fails or the lock is lost
- THEN the capability is revoked or becomes unusable no later than its existing expiry
#### Scenario: Task completion
- WHEN the task becomes terminal
- THEN the capability is revoked and subsequent writes are denied

### Requirement: Capability integrity (cooperative model)
A capability MUST bind to canonical project identity and the exact ZCode session ID and MUST
carry an integrity value (signature/MAC) produced by the Orchestrator over the canonical
claims. This is tamper-evidence within a cooperative workflow and is NOT an isolation boundary
against processes sharing the same OS rights.
#### Scenario: Cross-project/session reuse
- WHEN a capability is used from another project or session
- THEN the gate denies
#### Scenario: Tampered or unsafe storage
- WHEN the integrity value does not verify, or permissions cannot be established, or state is
  a symlink/reparse point
- THEN validation fails closed

### Requirement: Fail-closed decision
The gate MUST deny when a capability is missing, malformed, unsupported, expired, inaccessible,
inconsistent, or cannot be safely validated. Its ZCode entry MUST set `onError: "deny"`.
#### Scenario: Runtime failure
- WHEN the dispatcher/handler fails, times out, or emits malformed protocol output
- THEN ZCode denies the operation
#### Scenario: Expired capability
- WHEN capability expiry has passed
- THEN the gate denies

### Requirement: Standard mutation-route control
The gate MUST permit `Write`/`Edit` only with a valid capability and MUST deny `Bash`
(terminal/code-execution) for the duration of an active task authorization. Command safety
MUST NOT be inferred from regular expressions, command allowlists, or partial shell parsing.
Read-only tools are not blocked by this gate.
#### Scenario: Write/Edit authorized
- WHEN Write/Edit is requested with a valid capability and a permitted target
- THEN the gate allows it
#### Scenario: Bash during active authorization
- WHEN Bash is invoked while a task authorization is active
- THEN the gate denies it before execution
#### Scenario: Read-only tool
- WHEN a read-only tool is invoked
- THEN it is not blocked by this gate

### Requirement: Unconfirmed-tool policy
For any ZCode tool whose mutation coverage and payload schema are not empirically verified,
the gate MUST NOT claim protection and MUST NOT let the tool bypass the policy; such a tool
MUST be denied while a task authorization is active unless its read-only nature is verified.
#### Scenario: Unverified mutation tool
- WHEN an unverified mutation-capable tool is invoked during active authorization
- THEN the tool is denied and the coverage gap is reported
#### Scenario: No overclaim
- WHEN coverage of a tool is unverified
- THEN the implementation does not report complete write protection

### Requirement: Protected control state
The gate MUST deny writes to Manifest security/control files, capability state, Todoing lock
state, and generated ZCode hook configuration even with a valid capability. It MUST compose
with existing Manifest config write protection without weakening it.
#### Scenario: Protected target
- WHEN an authorized session attempts to modify protected control state
- THEN the gate denies

### Requirement: Independent hook configuration
The hook MUST have an explicit boolean enabled switch independent of other hooks. For new
projects that explicitly enable/migrate Manifest hook configuration, the `write_guard` group
and `task_write_gate` MUST be enabled by default. Existing explicit settings MUST be preserved;
projects without hooks MUST NOT be silently migrated.
#### Scenario: Independent disable
- WHEN the user disables Task Write Gate
- THEN only its effective registration is disabled and unrelated settings remain unchanged
#### Scenario: Explicit setup default
- WHEN a new project initializes or explicitly migrates hook configuration without overriding
  this setting
- THEN group and hook are enabled

### Requirement: Dependency and ordering
Task Write Gate MUST declare dependency on `session/project_context`. The synchronizer MUST
register it only when the dependency is effective. The dependency MUST NOT be treated as proof
that SessionStart executed successfully.
#### Scenario: Dependency disabled
- WHEN `project_context` is ineffective
- THEN Task Write Gate is not registered and the synchronizer reports the dependency

### Requirement: Preserve project and ZCode configuration
Implementation MUST use explicit migration, preserve existing Manifest values/checksum, foreign
ZCode hooks and unrelated configuration, and respect existing global `hooks.enabled: false`. It
MUST NOT modify AGENTS.md or context files.
#### Scenario: Project without hooks
- WHEN init/update runs on a valid project without hooks
- THEN no settings are silently added and existing config/checksum remain unchanged

### Requirement: Cross-platform verification
Implementation MUST include Windows and Linux automated tests for capability lifecycle,
session/project binding, permissions, expiry, lock loss, protected paths, Write/Edit
allow/deny, Bash denial, protocol output, and fail-closed behavior. Behavior MUST be verified
in the supported installed ZCode.
#### Scenario: Runtime verification blocked
- WHEN installed-ZCode verification cannot be performed
- THEN the change remains unverified and MUST NOT be marked complete

### Requirement: Explicit scope limitation
This version MUST NOT be presented as an OS-level security boundary or as protection against a
process that deliberately bypasses OS restrictions while running with the same OS rights.
#### Scenario: Documentation and claims
- WHEN documentation or diagnostics describe protections
- THEN they state that the current version controls the agent's standard operations only and
  does not provide OS-level isolation

<!-- Deferred hardening requirements are tracked in design.md ("Future security hardening")
     and proposal.md. They are intentionally not represented as active spec requirements
     because this version does not implement them. -->
