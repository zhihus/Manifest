# task-write-gate Specification

## Purpose
Require explicit, current Todoing task authorization for ZCode project file mutations without disclosing Todoing lock credentials to hooks or role agents, and prevent bypass through alternate mutation tools or compromised issuer boundaries.

## ADDED Requirements

### Requirement: Explicit session-bound task authorization
The system MUST allow a project write only when the current ZCode session has exactly one valid capability issued by the trusted Orchestrator after task approval and successful Todoing lock acquisition.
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
The Orchestrator MUST remain the sole custodian of the Todoing lock token. Capability MUST contain no token or reusable Todoing credential. Dispatcher, handler, broker, and role agents MUST NOT receive the token.
#### Scenario: Hook authorization
- WHEN the handler validates a capability
- THEN it uses only non-secret capability claims and signature and does not call Todoing using a lock token
#### Scenario: Role agent isolation
- WHEN a role agent starts
- THEN neither lock token nor capability mutation authority is included in its input

### Requirement: Capability lifecycle follows lock lifecycle
The Orchestrator MUST issue capability only after approval and lock acquisition; expiry MUST NOT exceed known lock expiry. It MUST renew only after successful lock heartbeat and revoke on lock loss, failed heartbeat, task terminal state, cancellation, or session end.
#### Scenario: Failed heartbeat
- WHEN heartbeat fails or lock is lost
- THEN capability is revoked or becomes unusable no later than its existing expiry
#### Scenario: Task completion
- WHEN task becomes terminal
- THEN capability is revoked and subsequent writes are denied

### Requirement: Capability issuer isolation
Capability signing and issuance MUST be protected by an OS-enforced trust boundary unavailable to role agents and the hook handler.
- The signing key MUST be held by a broker/service running under a distinct OS principal or a demonstrated equivalent OS-backed isolation mechanism.
- The broker MUST authenticate the Orchestrator caller using OS-enforced identity and accept issuance/renewal/revocation only from that identity.
- A separate process under the same OS identity, same-user filesystem ACLs, private file permissions, or an unauthenticated/local IPC endpoint MUST NOT count as isolation.
- The handler MUST have verification-only material and MUST NOT have access to signing authority or a broker signing operation.
- If this boundary cannot be implemented and tested on a supported platform, implementation MUST stop for an explicit architecture decision; it MUST NOT fall back to weaker isolation.
#### Scenario: Agent attempts to sign
- WHEN a role agent or hook handler attempts to read the private key or request capability signing
- THEN the OS denies access and the broker rejects the caller
#### Scenario: Orchestrator impersonation
- WHEN a process running as a role agent attempts to impersonate the Orchestrator
- THEN OS-enforced caller authentication rejects the request

### Requirement: Capability isolation and integrity
Capability MUST bind to canonical project identity and exact ZCode session ID and MUST carry a digital signature over canonical claims. The verifier MUST validate signature, schema, project/session binding, expiry, and protected target. Only the trusted Orchestrator, through the isolated broker, may cause valid capabilities to be created, renewed, or revoked.
#### Scenario: Cross-project/session reuse
- WHEN capability is used from another project or session
- THEN the gate denies
#### Scenario: Unsafe storage
- WHEN permissions cannot be established or state is a symlink/reparse point
- THEN validation fails closed

### Requirement: Complete mutation-route enforcement
The gate MUST prevent project file mutations through every supported ZCode tool and execution route, not only Write/Edit.
- The implementation MUST inventory supported mutation-capable tools, including file operations and terminal/shell/code-execution tools, against the supported ZCode version's actual event contract.
- Every mutation-capable tool MUST either be covered by a verified blocking PreToolUse rule with reliable target extraction, or be denied while Task Write Gate authorization is active.
- Arbitrary terminal/shell/code-execution MUST NOT remain available as an unguarded route. It MUST either execute inside a tested OS-enforced write boundary that applies to the process and all descendants, or be denied for the authorization lifetime.
- Regexes, command-name heuristics, allowlists, and partial shell parsing MUST NOT be treated as a security boundary for arbitrary commands.
- An unsupported or unclassifiable mutation-capable tool MUST be denied. The system MUST NOT claim complete write protection while any mutation route is unguarded.
#### Scenario: Terminal write attempt
- WHEN an authorized session attempts to mutate project files through a terminal or code-execution tool
- THEN the operation is subject to the same non-bypassable authorization boundary or the tool is denied before execution
#### Scenario: Unknown mutation tool
- WHEN a supported mutation-capable tool is not covered by a verified contract
- THEN the tool is denied and the coverage gap is reported
#### Scenario: Read-only tool
- WHEN a verified read-only tool is invoked
- THEN it is not blocked by this gate

### Requirement: Fail-closed decision
The gate MUST deny when capability is missing, malformed, unsupported, expired, inaccessible, inconsistent, or cannot be safely validated. Its ZCode entry MUST set `onError: "deny"`.
#### Scenario: Runtime failure
- WHEN dispatcher/handler fails, times out, or emits malformed protocol output
- THEN ZCode denies the operation
#### Scenario: Expired capability
- WHEN capability expiry has passed
- THEN the gate denies

### Requirement: Protected control state
The gate MUST deny writes to Manifest security/control files, capability/broker state, Todoing lock state, and generated ZCode hook configuration even with a valid capability. It MUST compose with existing Manifest config write protection without weakening it.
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
Implementation MUST include Windows and Linux automated tests for broker isolation, caller authentication, capability lifecycle, session/project binding, permissions, expiry, lock loss, protected paths, complete mutation-route enforcement, tool payload parsing, protocol output, and fail-closed behavior. It MUST be verified in supported installed ZCode, including Trust, /reload, authorized allow, unauthorized deny, and terminal bypass closure.
#### Scenario: Runtime verification blocked
- WHEN installed-ZCode GUI verification cannot be performed
- THEN change remains unverified and MUST NOT be marked complete

### Requirement: Architecture gate before implementation
Phase 2.1 architecture resolution MUST be completed and its evidence explicitly accepted before any Phase 2.2 production implementation begins.
#### Scenario: Blocker unresolved
- WHEN mutation-route completeness or issuer isolation cannot be demonstrated
- THEN implementation MUST NOT begin and the change remains blocked pending an explicit architecture decision
