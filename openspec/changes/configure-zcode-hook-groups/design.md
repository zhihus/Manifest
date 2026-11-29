# Design: Manifest hook configuration and ZCode synchronization

## Decisions

1. Use native ZCode workspace hooks in `.zcode/config.json`; do not create a plugin. Workspace hooks are project-scoped, individually represented in the ZCode configuration, and can be reviewed/trusted by ZCode.
2. Keep the source of truth in `.manifest/manifest.yaml`. ZCode configuration is generated output and must not be edited as the source of truth.
3. Model each hook with `enabled` and `depends_on`; each group has `enabled`. Effective state is the conjunction of the hook switch, group switch, and all prerequisite effective states.
4. Validate the entire graph before writing. Unknown IDs, duplicate IDs, missing groups, cycles, and enabled hooks with disabled prerequisites are errors. No partial synchronization.
5. Disabling a group preserves hook-level switches. Re-enabling it restores the prior selection. Disabling an individual prerequisite while dependents remain enabled is rejected with the dependent chain; no silent cascade.
6. Synchronize only entries whose command/arguments match the stable Manifest dispatcher identity. Preserve all foreign entries and unrelated JSON properties. Abort on ambiguous ownership or malformed JSON.
7. Do not install a daemon. Run synchronization during explicit Manifest init/update or by an explicit command. ZCode loads configuration at session start; changes require a new session or `/reload`.
8. Use a small Perl implementation with core `JSON::PP`; Perl is already a declared Manifest installer dependency. No new runtime package is introduced.
9. Blocking `PreToolUse` entries use ZCode `onError: "deny"`. This only protects the specific hook's operation; it does not make `Stop` an absolute barrier.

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
          mode: deny
          depends_on: [project_context]
```

All groups default to disabled for safe opt-in. Individual hook switches default to true so enabling a group activates its declared hooks. No hook executes unless its group and all dependencies are effective.

## Runtime boundaries

The first implementation delivers configuration validation and safe ZCode synchronization. Hook policy handlers are a separate catalog: only hooks with a concrete input contract, allow/deny rule, and executable test may be shipped as active handlers. The synchronization layer must reject unknown handler IDs rather than silently registering no-op hooks.

## ZCode contract

- Workspace file: `.zcode/config.json`.
- Top-level `hooks.enabled` and `hooks.events`.
- Runner: `process`.
- Workspace changes require Trust review.
- A new session or `/reload` is required after changes.
- For blocking PreToolUse handlers, set `onError: "deny"`.

Source: https://zcode.z.ai/en/docs/hooks
