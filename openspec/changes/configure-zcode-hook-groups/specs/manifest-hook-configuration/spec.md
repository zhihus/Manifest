# manifest-hook-configuration Specification

## Purpose

Define independently configurable Manifest hook groups and hooks, validate their dependency graph, and safely synchronize the effective hook set with native ZCode workspace hooks.

## ADDED Requirements

### Requirement: Backward-compatible configuration migration

The system MUST preserve an existing Manifest configuration and checksum byte-for-byte when no `hooks` section exists. Synchronization MUST NOT implicitly add settings, enable hooks, or rewrite the configuration. Adding hook settings requires an explicit migration that validates the existing checksum and schema, preserves unrelated values, and writes a matching checksum.

#### Scenario: Existing configuration without hook settings

- WHEN synchronization is requested for a valid format_version 1 configuration without a `hooks` section
- THEN no hook is installed or enabled
- AND the configuration and checksum remain byte-identical
- AND the report states that explicit migration is required

#### Scenario: Explicit hook configuration migration

- WHEN the user explicitly requests migration of a valid existing configuration
- THEN only the hook configuration section and checksum are changed
- AND all pre-existing configuration values remain unchanged

### Requirement: Strict Manifest hook configuration validation

The system MUST validate the complete hook configuration before changing files. Group and hook IDs MUST be unique and valid; every `enabled` value MUST be an explicit YAML boolean; every dependency MUST reference an existing hook; events and runner settings MUST be supported; matcher values MUST be valid and non-empty when supplied. Invalid values MUST produce actionable errors and MUST NOT be coerced to false, ignored, or silently defaulted.

#### Scenario: Invalid boolean or hook field

- WHEN a group or hook contains a missing or invalid required boolean, unsupported event, invalid matcher, or unsupported runner setting
- THEN validation fails with the exact configuration path and reason
- AND no configuration is changed

#### Scenario: Unknown or duplicate hook ID

- WHEN an ID is duplicated or a dependency references an unknown hook
- THEN validation fails and identifies the conflicting IDs
- AND no ZCode configuration is written

### Requirement: Independent group and hook switches

The system MUST store one boolean `enabled` switch for each hook group and hook. Effective state MUST be derived from the group switch, hook switch, and all dependencies. Group switches MUST NOT modify individual hook switches.

#### Scenario: Group disabled

- WHEN a group is disabled
- THEN none of its hooks are registered as active ZCode hooks
- AND every individual hook setting remains unchanged

#### Scenario: Group re-enabled

- WHEN a previously disabled group is enabled
- THEN its previously enabled hooks become effective again if all dependencies are effective
- AND previously disabled hooks remain disabled

#### Scenario: Individual hook disabled

- WHEN an individual hook is disabled and no enabled hook depends on it
- THEN only that hook is omitted from the effective hook set

### Requirement: Dependency validation

The system MUST validate all hook IDs, group references, and dependency edges before synchronization. The dependency graph MUST be acyclic. A hook MUST NOT be effective when any dependency is ineffective. Dependencies govern configuration activation only; they MUST NOT be treated as proof that a hook on another ZCode event ran successfully.

#### Scenario: Individual prerequisite disabled with active dependents

- WHEN a user disables a prerequisite while enabled dependents reference it
- THEN the validator identifies all affected dependents and offers cascade-disable or cancellation
- AND no settings are changed before confirmation
- AND cascade-disable sets affected dependent switches to false recursively

#### Scenario: Cross-group prerequisite group disabled

- WHEN a group containing a prerequisite is disabled
- THEN its group switch becomes false while individual switches in all groups remain unchanged
- AND dependent hooks in other groups become ineffective and are not registered
- AND the user is warned about affected hooks

#### Scenario: Dependency cycle

- WHEN the graph contains a cycle
- THEN validation fails with the cycle path
- AND no ZCode configuration is written

### Requirement: Generate the native ZCode workspace-hook schema

The synchronizer MUST generate the documented ZCode schema, not a Manifest-specific flat list. `hooks.events` MUST be an object keyed by event name. Each value MUST be an array of matcher groups; each matcher group MUST contain a `hooks` array and MUST include `matcher` only when a non-empty matcher is configured. Each generated process handler MUST use the supported process-runner fields, including `type: "process"`, `command`, `args`, `enabled`, and `timeoutMs` when configured. Manifest `on_error: deny` MUST map to ZCode `onError: "deny"`. The implementation MUST be checked against the current official ZCode hook contract and the supported installed version.

#### Scenario: Event and matcher generation

- WHEN multiple Manifest hooks target the same event with different matchers
- THEN the generated event contains the corresponding matcher groups and nested hook arrays
- AND each matcher is preserved exactly
- AND hooks without a matcher do not receive an empty matcher value

#### Scenario: Blocking hook configuration

- WHEN a blocking hook declares `on_error: deny`
- THEN its generated process handler contains `onError: "deny"`
- AND its dispatcher returns a valid explicit ZCode decision or a non-zero failure status

### Requirement: Safe ownership and preservation

The synchronizer MUST preserve unrelated JSON fields and all hooks not owned by Manifest. It MUST identify Manifest-owned entries using a stable, explicit marker carried through supported runner data (the dispatcher command and a dedicated hook-ID argument); it MUST NOT rely on undocumented custom JSON properties. It MUST modify or remove only entries whose ownership marker and dispatcher identity both match. Ambiguous ownership, duplicate markers, or malformed/unsupported structures MUST cause a safe failure without overwriting user data.

#### Scenario: Foreign hook preservation

- WHEN synchronization runs with existing user-created ZCode hooks
- THEN all foreign hook entries remain structurally identical as JSON values
- AND only unambiguously Manifest-owned entries are added, updated, or removed

#### Scenario: Ownership collision

- WHEN an entry partially matches the Manifest dispatcher identity or contains conflicting ownership markers
- THEN synchronization stops and reports the conflicting event and entry
- AND the original ZCode configuration remains unchanged

### Requirement: Respect ZCode global hook switch

The synchronizer MUST NOT change an existing `hooks.enabled: false` global ZCode switch. If Manifest hooks are configured as enabled while the global switch is false, synchronization MUST report that they cannot run until the user enables the global switch. A newly created workspace config may set `hooks.enabled: true` only after the user explicitly enables at least one Manifest group.

#### Scenario: Existing global hook switch disabled

- WHEN the existing ZCode config has `hooks.enabled: false`
- THEN the synchronizer preserves that value
- AND reports that Manifest hooks are globally disabled
- AND does not claim that any hook is active

### Requirement: Atomic and idempotent ZCode synchronization

The system MUST validate the complete source configuration and existing ZCode JSON before writing. It MUST write the complete result to a temporary file in the target directory, validate the serialized result, and replace the target using a platform-safe atomic replacement operation. If replacement is unsupported or fails, the original file MUST remain intact. Synchronization MUST be idempotent and MUST NOT leave partial output.

#### Scenario: Invalid ZCode configuration

- WHEN `.zcode/config.json` exists but is malformed or has an unsupported structure
- THEN synchronization stops without changing it

#### Scenario: Atomic write failure

- WHEN temporary-file creation, serialization, validation, or replacement fails
- THEN the original configuration remains intact
- AND the error is reported

#### Scenario: Repeated synchronization

- WHEN synchronization runs twice with unchanged Manifest settings
- THEN the second run produces no semantic configuration change

### Requirement: Manifest hook dispatcher

Every generated process hook MUST invoke the Manifest dispatcher with a stable hook ID. The dispatcher MUST resolve that ID only against the validated Manifest hook catalog, invoke only the declared handler, pass ZCode event input through stdin without shell interpolation, and return a ZCode-compatible result. It MUST reject unknown IDs, path traversal, handlers outside the approved hook root, malformed input, and unsupported handler definitions. It MUST propagate handler exit status and enforce configured timeouts. No production handler may be registered without an approved input contract, policy, and executable test.

#### Scenario: Unknown hook ID or unsafe handler path

- WHEN the dispatcher receives an unknown ID or a handler path outside the approved root
- THEN it refuses execution and returns a non-zero status
- AND it does not execute another handler

#### Scenario: Handler failure

- WHEN a handler fails, times out, or returns malformed output
- THEN the dispatcher reports the failure and returns a non-zero status
- AND blocking hooks rely on ZCode `onError: "deny"` to deny the operation

### Requirement: Blocking hook failure policy

Every shipped blocking `PreToolUse` handler MUST use ZCode's deny-on-error behavior and MUST return an explicit deny result when its policy condition is violated. The configuration infrastructure MUST preserve this policy in generated entries.

#### Scenario: Blocking hook runtime failure

- WHEN a blocking PreToolUse handler times out, exits unexpectedly, or returns malformed output
- THEN ZCode denies the tool operation

#### Scenario: No production handler without an approved contract

- WHEN a handler has no approved input contract, policy condition, allow/deny result, and executable test
- THEN it is not included in the production hook catalog

### Requirement: Explicit lifecycle integration without a background service

The synchronizer MUST run during explicit Manifest initialization and update operations and MUST be available through an explicit synchronization command. It MUST NOT install a persistent background process. Init/update integration MUST be idempotent, preserve existing project data, and report when migration or ZCode Trust approval is required. After configuration changes, the user MUST be told to start a new ZCode session or use `/reload`.

#### Scenario: Configuration updated during a session

- WHEN hook settings are changed after a ZCode session has started
- THEN the user is told to start a new session or use `/reload`

#### Scenario: Init/update synchronization

- WHEN Manifest init or update is run for a project with migrated hook settings
- THEN validation and synchronization run as part of that operation
- AND a repeated init/update does not duplicate or reorder equivalent hook entries

#### Scenario: No background service

- WHEN Manifest is installed or updated
- THEN no daemon, scheduled task, or persistent background process is created
