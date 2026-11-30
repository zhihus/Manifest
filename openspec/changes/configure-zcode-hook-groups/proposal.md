# Proposal: Configure Manifest hook groups

## Why

Manifest needs independently switchable ZCode hooks, grouped by responsibility. Group switches must not erase per-hook preferences, and dependency handling must prevent active hooks from running without prerequisites.

## Scope

- Add a validated hook configuration model to `.manifest/manifest.yaml`.
- Support group-level and hook-level switches plus a dependency DAG.
- Synchronize only Manifest-owned workspace hooks into `.zcode/config.json`.
- Preserve foreign ZCode hooks and unrelated configuration.
- Provide deterministic validation and regression tests.

## Out of scope

- A plugin: native ZCode workspace hooks are sufficient.
- A background service.
- Inventing project-specific task policies before their contracts are defined.
- Modifying connected-project source code from the Manifest repository.

## Authorization

The user explicitly authorized this implementation without a Todoing task. The branch therefore uses a descriptive name rather than a Todoing task ID. This exception is limited to this change.
