# manifest-hook-configuration Specification

## Purpose

Define independently configurable Manifest hook groups and hooks, validate their dependency graph, and synchronize the effective hook set with native ZCode workspace hooks.

## Requirements

### Requirement: Backward-compatible configuration migration

The system MUST preserve existing Manifest configuration and checksum byte-for-byte when the configuration has no `hooks` section. It MUST NOT enable hooks or rewrite configuration implicitly. Adding hook settings to an existing project requires an explicit migration operation that validates the existing checksum and schema, preserves all unrelated settings, and writes a matching checksum.

#### Scenario: Existing configuration without hook settings

- WHEN synchronization is requested for a valid format_version 1 configuration without a `hooks` section
- THEN no hook is installed or enabled
- AND the configuration and checksum remain byte-identical
- AND the report states that explicit migration is required

#### Scenario: Explicit hook configuration migration

- WHEN the user explicitly requests migration of a valid existing configuration
- THEN only the new hook configuration section and checksum are changed
- AND all pre-existing configuration values remain unchanged

### Requirement: Independent group and hook switches

The system MUST store one boolean `enabled` switch for each hook group and each hook. The effective state MUST be derived from the group switch, hook switch, and all dependencies. Group switches MUST NOT modify individual hook switches.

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
- AND cascade-disable sets the affected dependent switches to false recursively

#### Scenario: Cross-group prerequisite group disabled

- WHEN a group containing a prerequisite is disabled
- THEN the group switch becomes false while individual switches in all groups remain unchanged
- AND dependent hooks in other groups become ineffective and are not registered
- AND the user is warned about the affected hooks

#### Scenario: Dependency cycle

- WHEN the graph contains a cycle
- THEN validation fails with the cycle path
- AND no ZCode configuration is written

#### Scenario: Unknown dependency

- WHEN a hook references an unknown hook ID
- THEN validation fails with the hook and unknown dependency IDs
- AND no ZCode configuration is written

### Requirement: Respect ZCode global hook switch

The synchronizer MUST NOT change an existing `hooks.enabled: false` global ZCode switch, because doing so could activate unrelated user hooks. If Manifest hooks are configured as enabled while the global switch is false, synchronization MUST report that they cannot run until the user enables the global switch. A newly created workspace config may set `hooks.enabled: true` only after the user explicitly enables at least one Manifest group.

#### Scenario: Existing global hook switch disabled

- WHEN the existing ZCode config has `hooks.enabled: false`
- THEN the synchronizer preserves that value
- AND reports that Manifest hooks are globally disabled
- AND does not claim that any hook is active

### Requirement: Safe ZCode synchronization

The system MUST generate native workspace hooks in `.zcode/config.json`. It MUST preserve unrelated JSON fields and all hooks not owned by Manifest. It MUST be idempotent and MUST NOT write a partial configuration.

#### Scenario: Foreign hook preservation

- WHEN synchronization runs with existing user-created ZCode hooks
- THEN all foreign hook entries remain structurally identical as JSON values
- AND only Manifest-owned entries are added, updated, or removed

#### Scenario: Invalid ZCode configuration

- WHEN `.zcode/config.json` exists but is malformed or has an unsupported structure
- THEN synchronization stops without changing it

#### Scenario: Repeated synchronization

- WHEN synchronization runs twice with unchanged Manifest settings
- THEN the second run produces no semantic configuration change

### Requirement: Blocking hook failure policy

Every shipped blocking `PreToolUse` handler MUST use ZCode's deny-on-error behavior. A handler MUST return an explicit deny result when its policy condition is violated. The configuration infrastructure MUST preserve this policy in generated entries.

#### Scenario: Blocking hook runtime failure

- WHEN a blocking PreToolUse handler times out, exits unexpectedly, or returns malformed output
- THEN ZCode denies the tool operation

#### Scenario: No production handler without an approved contract

- WHEN a handler has no approved input contract, policy condition, allow/deny result, and executable test
- THEN it is not included in the production hook catalog

### Requirement: No background service

The system MUST synchronize hooks only during explicit initialization/update or an explicit synchronization command. It MUST NOT install a persistent background process.

#### Scenario: Configuration updated during a session

- WHEN hook settings are changed after a ZCode session has started
- THEN the user is told to start a new session or use `/reload`
