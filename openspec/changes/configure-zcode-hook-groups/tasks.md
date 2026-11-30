## 1. Configuration contract

- [x] FR 1.1 Define the initial Manifest hook configuration model and dependency semantics. Update `docs/architecture/hooks-configuration.ru.md`, `docs/architecture/hooks-configuration.en.md`, and the OpenSpec spec. Stop when group/hook fields and dependency semantics agree. Default values and the production hook catalog remain explicit approval items.
  Maps to scenarios: Group disabled, Group re-enabled, Individual hook disabled

## 2. Validator and synchronizer

- [ ] FR 2.1 Implement the dependency-graph validator and deterministic effective-state resolver in the manifest-init skill. Add tests for unknown IDs, cycles, disabled prerequisites, and cross-group dependencies. Stop when all graph fixtures pass.
  Maps to scenarios: Individual prerequisite disabled with active dependents, Cross-group prerequisite group disabled, Dependency cycle, Unknown dependency

- [ ] FR 2.2 Implement safe ZCode workspace-hook synchronization, ownership detection, preservation, and idempotence. Stop when fixtures prove foreign entries are preserved and repeated sync is semantically unchanged.
  Maps to scenarios: Foreign hook preservation, Existing global hook switch disabled, Invalid ZCode configuration, Repeated synchronization

## 3. Runtime and integration

- [ ] FR 3.1 Add protocol-level test fixtures for blocking `PreToolUse` handlers, including `onError: "deny"`, explicit deny output, timeout and malformed-output cases. Do not ship a production handler without an approved policy contract. Stop when all fixture outcomes match the ZCode contract.
  Maps to scenarios: Blocking hook runtime failure

- [ ] FR 3.2 Add explicit, checksum-safe migration for existing format_version 1 configurations; integrate synchronization into Manifest init/update and document Trust plus reload behavior. Stop when legacy configurations remain unchanged unless migration is explicitly requested, and migrated configurations preserve all existing values.
  Maps to scenarios: Existing configuration without hook settings, Explicit hook configuration migration, Configuration updated during a session, No background service
