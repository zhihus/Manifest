> This change currently contains the approved design and implementation plan only. No implementation task is complete.

## 1. Canonical schema

- [ ] FR 1.1 Define and document the complete v2 schema, defaults, setting descriptions, ownership boundaries, and exact key paths. Reconcile all current contradictions, especially Todoing/OpenSpec defaults and hook defaults.
  Stop: one normative schema example and one complete key/default/meaning table exist; no ambiguous setting remains.
- [ ] FR 1.2 Implement one shared schema/catalog used by config generation, validation, reporting, and runtime consumers.
  Stop: all consumers validate and read the same v2 key set; duplicated key lists are removed where practical.

## 2. Migration

- [ ] FR 2.1 Implement explicit v1-to-v2 migration with checksum verification, exact key mapping, atomic replacement, recoverable backup, and structured report.
  Stop: valid configs migrate without value loss; ambiguous/invalid configs remain byte-identical.
- [ ] FR 2.2 Add migration regression tests for every mapping, unknown keys, enabled obsolete gates, invalid booleans, checksum errors, interruption, atomic-write failure, and repeat execution.
  Stop: all migration scenarios have automated tests.

## 3. Consumers and documentation

- [ ] FR 3.1 Update manifest-init generation, validation, CLI options, and hook synchronization to use v2 paths only. Seed the approved Task Write Gate chain in new configurations.
  Stop: newly generated config validates and hook sync consumes the same canonical source.
- [ ] FR 3.2 Update the manifest-init skill, RU/EN workflow runbooks, architecture docs, templates, and OpenSpec baseline specs. Remove obsolete key names and contradictory defaults.
  Stop: repository-wide search finds no active v1 paths except migration code and historical/archive records.
- [ ] FR 3.3 Update tests and CI fixtures for the v2 schema; verify Todoing, OpenSpec, and ZCode native configuration files remain separate and unchanged except for their documented owned operations.
  Stop: relevant local tests and CI validation pass; foreign tool settings are preserved.

## Acceptance

- [ ] One authoritative Manifest settings file exists.
- [ ] The checksum sidecar contains no settings.
- [ ] Todoing, OpenSpec, and ZCode retain native configuration files.
- [ ] Every setting name describes its meaning and has one default.
- [ ] Existing v1 projects require explicit migration; no implicit rewrite occurs.
- [ ] All relevant tests and OpenSpec validation pass.
