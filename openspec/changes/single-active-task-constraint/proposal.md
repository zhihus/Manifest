# Make the single-active-task policy configurable

## Why

A fixed one-active-task rule prevents independent agents from working on
separate tasks. Some projects and sessions require strict serial execution;
others benefit from parallel execution.

## What Changes

- Add optional boolean configuration key
  `workflow.single_active_task.enabled` to `.manifest/manifest.yaml`.
- Treat an absent key as `false` for backward compatibility.
- When `true`, enforce at most one active task project-wide.
- When `false` or absent, permit concurrent independent tasks and multiple
  role agents.
- Keep one Main Orchestrator per project as the sole Todoing API client.
- Define a fail-closed pre-dispatch inventory check using `store.info`,
  `task.list(archive_state="all")`, and session-owned lock records.
- Remove unconditional prohibitions on parallel execution.
- Preserve task-local locks, review, lifecycle, dependency rules, and
  single-writer-per-worktree safety.

## Compatibility

Newly initialized projects receive the key with value `false`. Existing
configurations without the key remain valid and behave as `false`; no
automatic migration or rewrite is performed. If present, the value must be
boolean and the installer validates it.

## Enforcement boundary

The Main Orchestrator checks the policy before dispatch. Todoing hides tasks
locked by another owner from `task.list`, but `store.info.task_count`
includes every task, including archived records. Comparing that count with
the visible all-archive task list plus the Orchestrator's own known locked
tasks detects unknown locks or concurrent store changes and fails closed.

This is not an atomic project-wide mutex. It relies on one Main Orchestrator
being the sole Todoing API client for the project. Direct API clients that
bypass Manifest are outside this procedural boundary and are not technically
blocked.