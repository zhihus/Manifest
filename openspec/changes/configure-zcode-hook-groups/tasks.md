## 1. Configuration contract

- [ ] FR 1.1 Define the Manifest hook configuration schema and defaults. Update `docs/architecture/hooks-configuration.ru.md`, `docs/architecture/hooks-configuration.en.md`, and the OpenSpec spec. Stop when group/hook fields, defaults, dependency semantics, and migration behavior agree.
  Maps to scenarios: Group disabled, Group re-enabled, Individual hook disabled

## 2. Validator and synchronizer

- [ ] FR 2.1 Implement the dependency-graph validator and deterministic effective-state resolver in the manifest-init skill. Add tests for unknown IDs, cycles, disabled prerequisites, and cross-group dependencies. Stop when all graph fixtures pass.
  Maps to scenarios: Prerequisite disabled with active dependent, Dependency cycle, Unknown dependency

- [ ] FR 2.2 Implement safe ZCode workspace-hook synchronization, ownership detection, preservation, and idempotence. Stop when fixtures prove foreign entries are preserved and repeated sync is semantically unchanged.
  Maps to scenarios: Foreign hook preservation, Invalid ZCode configuration, Repeated synchronization

## 3. Runtime and integration

- [ ] FR 3.1 Add only concrete hook handlers with defined policy contracts; register blocking handlers with `onError: "deny"`. Stop when every shipped handler has an executable allow/deny test.
  Maps to scenarios: Blocking hook runtime failure

- [ ] FR 3.2 Integrate explicit synchronization into Manifest init/update and document Trust plus reload behavior. Stop when initialization does not overwrite existing configuration and the documented manual sync path works.
  Maps to scenarios: Configuration updated during a session, No background service
