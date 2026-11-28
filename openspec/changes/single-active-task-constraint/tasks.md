## 1. Configuration contract

- [x] Define optional boolean `workflow.single_active_task.enabled`.
- [x] Define absent key as `false`; explicitly write `false` for new projects.
- [x] Define project-wide scope and active statuses/outcomes.
- [x] Preserve one Main Orchestrator and permit parallel role agents in disabled mode.

## 2. Configuration implementation

- [x] Add default `workflow.single_active_task.enabled: false` to new Manifest configs.
- [x] Validate the value when present; preserve existing configs without the key.
- [x] Add installer regression coverage for default and invalid values.

## 3. Normative workflow

- [x] Update the Todoing agent workflow reference.
- [x] Update connected-agent onboarding in Russian and English.
- [x] Update workflow runbooks in Russian and English.
- [x] Remove unconditional prohibitions on parallel task execution.
- [x] Specify fail-closed inventory reconciliation and the API enforcement boundary.
- [x] Preserve task-local locks and single-writer worktree safety.

## 4. Verification

- [x] Run installer tests and verify generated config/checksum.
- [x] Verify backward compatibility for existing config without the key.
- [x] Search for remaining unconditional project-wide parallel-execution bans.
- [x] Validate the OpenSpec change and all config examples.