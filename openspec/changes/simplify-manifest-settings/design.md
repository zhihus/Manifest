# Design: simplify-manifest-settings

## Decisions

1. **One Manifest source of truth.** All user-adjustable Manifest project settings live in `.manifest/manifest.yaml`. No second Manifest settings file is introduced.
2. **Checksum is not configuration.** Keep `.manifest/manifest.yaml.checksum` as a separate integrity sidecar. It contains only the digest and format marker; it is not a settings file and must not be merged into YAML.
3. **Keep native tool files separate.**
   - `.todoing/config.toml` belongs to Todoing.
   - `openspec/config.yaml` belongs to OpenSpec.
   - `.zcode/config.json` belongs to ZCode. Manifest generates/synchronizes only its owned hook entries there; the file is a runtime projection, not the source of Manifest hook policy.
4. Internal implementation data such as `hook-catalog.json` is not user configuration and remains a code-owned catalog.
5. Introduce `format_version: 2` because canonical setting paths change. Version 1 is read only by the explicit migration command; ordinary init/update must not rewrite it.
6. Keep the existing project metadata fields and the meaning of each approved control. Change names/structure, not behavior, except correcting documented defaults to the current approved contract: Todoing and OpenSpec both default to enabled for new projects.
7. Use explicit domain nesting and names that state the controlled action:
   - `integrations.todoing.enabled`
   - `integrations.openspec.enabled`
   - `context_files.<id>.installation.enabled`
   - `checks.workflow.preflight.enabled`
   - `checks.git.hook_installation.enabled`
   - `checks.git.validation.enabled`
   - `checks.openspec.validation.enabled`
   - `checks.tests.execution.enabled`
   - `checks.review.automated_gate.enabled`
   - `hooks.groups.<group>.enabled` and `hooks.groups.<group>.hooks.<hook>.enabled`
8. Remove `checks.additional_gates.enabled`. It has no defined behavior. A future gate must be introduced with a specific name, purpose, default, and acceptance scenarios.
9. `hooks` in Manifest configuration means ZCode workspace hooks only. Git hook installation remains a separate control under `checks.git.hook_installation`.
10. Preserve the approved Task Write Gate policy: its group and hook are enabled by default, together with all declared prerequisites. Other groups/hooks retain their explicitly approved defaults; no implicit enablement from missing values.
11. All booleans are explicit YAML booleans. Missing, malformed, duplicate, unknown, or unsupported settings fail validation with the exact key. No string-to-boolean coercion and no silent defaults for existing configurations.
12. Context-file switches control installation eligibility only. They do not mean the file is actively loaded, and setting one to false never deletes or archives an existing file.
13. Mandatory integrity checks and installer safety checks are not configurable.
14. New configuration generation, schema validation, hook validation, and all consumers must use the same schema definition/contract. Avoid parallel lists of key names in unrelated scripts where a shared catalog/schema can be used.

## Target configuration example

This is the structural contract; the complete hook catalog and supported context-file IDs remain defined by their existing specifications.

```yaml
format_version: 2

project:
  name: "Example"
  tracks: code
  created: "2026-11-30"

integrations:
  todoing:
    enabled: true
  openspec:
    enabled: true

context_files:
  agents:
    installation:
      enabled: false

checks:
  workflow:
    preflight:
      enabled: false
  git:
    hook_installation:
      enabled: false
    validation:
      enabled: false
  openspec:
    validation:
      enabled: false
  tests:
    execution:
      enabled: false
  review:
    automated_gate:
      enabled: false

hooks:
  groups:
    session:
      enabled: true
      hooks:
        project_context:
          enabled: true
          depends_on: []
    task_lifecycle:
      enabled: true
      hooks:
        task_exists:
          enabled: true
          depends_on: [project_context]
    write_guard:
      enabled: true
      hooks:
        task_write_gate:
          enabled: true
          depends_on: [project_context, task_exists]
```

The example shows the naming and ownership boundaries. The final default hook graph must include only catalogued, implemented handlers and their real dependencies.

## Version 1 to version 2 key mapping

| Version 1 path | Version 2 path |
|---|---|
| `components.todoing.enabled` | `integrations.todoing.enabled` |
| `components.openspec.enabled` | `integrations.openspec.enabled` |
| `context_files.<id>.enabled` | `context_files.<id>.installation.enabled` |
| `checks.workflow_preflight.enabled` | `checks.workflow.preflight.enabled` |
| `checks.git_hooks.enabled` | `checks.git.hook_installation.enabled` |
| `checks.git_checks.enabled` | `checks.git.validation.enabled` |
| `checks.openspec_validation.enabled` | `checks.openspec.validation.enabled` |
| `checks.tests.enabled` | `checks.tests.execution.enabled` |
| `checks.review_gate.enabled` | `checks.review.automated_gate.enabled` |
| `hooks.groups...` | Same path; validate against the v2 hook schema |
| `project.*` | Same path |

`checks.additional_gates.enabled` has no v2 mapping because it does not identify a defined operation. If it is true, migration MUST stop for a user decision. If false, migration may remove it only after listing the removal in the report and obtaining confirmation.

## Migration

- Add an explicit migration operation from format version 1 to 2.
- Verify the existing checksum and validate the entire v1 configuration before migration.
- Map every known v1 key to exactly one v2 key. Preserve every value, including false values; apply approved defaults only for newly introduced settings whose behavior is unambiguous.
- Do not silently discard unknown keys or `additional_gates`. If it is enabled, or contains data that cannot be mapped, stop and request a decision. If it is false, remove it only with an explicit migration report.
- Preserve project metadata and all hook group/hook preferences. Add Task Write Gate defaults only when the old configuration has no hook section and the migration is explicitly approved to seed the currently approved baseline; never overwrite existing hook preferences.
- Write the new YAML and checksum atomically. Keep a recoverable backup until both writes and post-write validation succeed.
- Ordinary initialization, update, and hook sync must not migrate an existing v1 configuration implicitly.
- Migration must be idempotent: a v2 configuration is reported as already current and left byte-identical.

## Validation and compatibility

- All Manifest consumers read v2 canonical paths only after schema validation.
- A v1 config is rejected by normal runtime with a clear `MIGRATION_REQUIRED` message; it is not interpreted partially.
- ZCode synchronization reads only the `hooks` section from the validated Manifest config and preserves all foreign ZCode entries.
- Todoing and OpenSpec integration switches do not replace or duplicate settings inside their native config files.
- Tests cover generated defaults, every key mapping, unknown keys, invalid types, checksum mismatch, interrupted migration, atomic replacement failure, idempotence, and preservation of foreign tool settings.
