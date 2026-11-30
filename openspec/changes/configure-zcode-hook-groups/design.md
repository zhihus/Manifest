# Design: Manifest hook configuration and ZCode synchronization

## Decisions

1. Use native ZCode workspace hooks in `.zcode/config.json`; do not create a plugin. Workspace hooks are project-scoped, individually represented in the ZCode configuration, and can be reviewed/trusted by ZCode.
2. Keep the source of truth in `.manifest/manifest.yaml`. ZCode configuration is generated output and must not be edited as the source of truth. Existing format_version 1 configurations without a `hooks` section remain byte-identical; hook activation requires an explicit migration that verifies and updates the checksum.
3. Model each hook with `enabled` and `depends_on`; each group has `enabled`. Effective state is the conjunction of the hook switch, group switch, and all prerequisite effective states. Dependencies govern configuration activation only; they do not assert successful runtime execution across different ZCode events.
4. Validate the entire graph before writing. Topological sorting validates and evaluates the activation graph; it does not reorder ZCode event execution. Unknown IDs, duplicate IDs, missing groups, and cycles are errors. Disabling an individual prerequisite prompts for recursive dependent disable or cancellation; disabling a group preserves all individual switches, warns about cross-group dependents, and leaves them ineffective until prerequisites are re-enabled. No partial synchronization.
5. Disabling a group preserves hook-level switches. Re-enabling it restores the prior selection. Disabling an individual prerequisite prompts the user to disable all affected dependents recursively or cancel; no silent cascade.
6. Identify generated entries only through supported runner data: the fixed dispatcher command plus a dedicated stable hook-ID argument. Do not add undocumented custom JSON properties to ZCode entries. Require both identity parts to match before updating or deleting an entry. Preserve foreign entries and unrelated JSON properties; abort on partial matches, duplicate markers, ambiguous ownership, malformed JSON, or unsupported structure.
7. Generate the documented ZCode structure: `hooks.events` is an object keyed by event; each value is an array of matcher groups; each matcher group contains a `hooks` array. Generate supported process-runner fields only (`type`, `command`, `args`, `enabled`, optional `timeoutMs`, and applicable `onError`). Preserve `matcher`; omit it when unset rather than emitting an empty string. Do not change an existing `hooks.enabled: false` global switch. Create a new workspace config with `hooks.enabled: true` only when the user explicitly enables at least one Manifest group.
8. Validate source and destination fully before writing. Serialize to a temporary file in the target directory, validate the serialized JSON, then use a platform-safe atomic replacement. If replacement fails, leave the original intact. Run synchronization during explicit Manifest init/update or by an explicit command; do not install a daemon. ZCode loads configuration at session start; changes require a new session or `/reload`.
9. Implement a dispatcher that accepts a stable hook ID, resolves it only against the validated Manifest catalog, validates handler paths remain inside the approved hook root, passes ZCode stdin to the handler without shell interpolation, enforces timeouts, validates output, and propagates exit status. Unknown IDs and unsafe paths fail closed. Use a small Perl implementation with core `JSON::PP`; no new runtime package is introduced.
10. Blocking `PreToolUse` entries use ZCode `onError: "deny"`. This only protects the specific hook's operation; it does not make `Stop` an absolute barrier.

## Configuration shape

```yaml
hooks:
  groups:
    session:
      enabled: false
      hooks:
        project_context:
          enabled: true
          event: SessionStart
          depends_on: []
    write_guard:
      enabled: false
      hooks:
        manifest_config_write_guard:
          enabled: true
          event: PreToolUse
          matcher: Write|Edit
          on_error: deny
          depends_on: [project_context]
```

Default values for groups and individual hooks are not yet approved. The schema must require explicit boolean values; the installer must not infer or silently enable a hook. A safe initial default policy must be approved before production handlers are shipped.

## Runtime boundaries

The first implementation delivers configuration validation and safe ZCode synchronization. Hook policy handlers are a separate catalog: only hooks with a concrete input contract, allow/deny rule, and executable test may be shipped as active handlers. The synchronization layer must reject unknown handler IDs rather than silently registering no-op hooks.

## ZCode contract

- Workspace file: `.zcode/config.json`.
- Top-level `hooks.enabled` and `hooks.events`.
- Runner: `process`.
- Workspace changes require Trust review.
- A new session or `/reload` is required after changes.
- For blocking PreToolUse handlers, map Manifest `on_error: deny` to ZCode `onError: "deny"`.

Source: https://zcode.z.ai/en/docs/hooks

11. Treat every group and individual hook switch as an independent control. Changing one switch must not rewrite the stored values of other switches. Effective-state recalculation may deactivate dependents, but must never silently change their configured `enabled` values. Re-enabling a prerequisite restores dependents only when their own switches remain enabled. The UI/CLI must identify the exact affected hooks before applying a dependency-driven disable; cancellation leaves the configuration unchanged.
