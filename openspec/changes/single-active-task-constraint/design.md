# Design: configurable single-active-task policy

## Configuration

Optional key in `.manifest/manifest.yaml`:

```yaml
workflow:
  single_active_task:
    enabled: true
```

- Missing key is equivalent to `false`.
- When present, only boolean values are valid.
- `true`: one active Todoing task across the entire connected project.
- `false`: no project-wide active-task cap.

Newly initialized projects explicitly receive `enabled: false`. Existing
configurations without the key are not rewritten or migrated.

## Scope and concurrency model

The setting controls the number of independent tasks that may be active
project-wide; it does not limit the number of role agents assigned to one
task. Keep exactly one Main Orchestrator per project. It is the only Todoing
API client and lock-token custodian. When the cap is disabled, that
Orchestrator may dispatch multiple independent task workflows to role agents
concurrently. Each parallel task must use an isolated worktree; a worktree
must never have overlapping writers. Stages within an individual task retain
their defined order.

Active tasks have status `in_progress`, `review`, or `verified` and no
terminal outcome. `backlog` and `ready` are not active. Outcomes
`completed` and `cancelled` are terminal. Creating or preparing a task
does not consume an active-task slot.

## Pre-dispatch inventory reconciliation

Todoing API v1 provides:

- `store.info` returns `task_count`, counting all task rows.
- `task.list` supports `archive_state: "all"`, returning all non-locked
  tasks including archived tasks.
- `task.list` omits every task locked by another client, without returning
  even its ID.
- The Main Orchestrator can read tasks whose locks it owns through
  `task.get` with the corresponding lock token.

When the cap is enabled, before starting each new, distinct Todoing task (not
before role-agent handoffs within an already active task):

1. Call `store.info` and obtain `task_count`.
2. Call `task.list` with `archive_state: "all"` and no limit.
3. Count currently active locks owned by this Main Orchestrator session.
   Read each such task through `task.get` with its token.
4. Require:
   `task_count = visible_task_count + session_owned_locked_task_count`.
   If not, stop. The difference indicates an unknown lock, concurrent store
   mutation, or stale orchestration state; the current API cannot safely
   determine the hidden task's status.
5. Inspect all visible and session-owned tasks. If another task is active,
   block the new task dispatch and report the blocking task. A role handoff or
   stage transition within the already active task remains permitted.

This check is valid under the sole-API-client rule: role agents never call
Todoing, and only the Main Orchestrator creates or changes tasks and locks.
The separate API calls are not a database snapshot; direct concurrent clients
could race the check. Therefore this remains a procedural guard, not an
atomic project-wide mutex. If the sole-client authority boundary is violated,
Manifest cannot guarantee the cap.

## Disabled mode

When the setting is false or absent, independent tasks may be dispatched
concurrently to multiple role agents. Each task retains its own lock, lifecycle,
review, dependency checks, and recovery. Separate worktrees are mandatory for
parallel task writers; a shared worktree remains single-writer.

## Compatibility

No Todoing binary, API, or store migration is required. Existing task data,
task-local locks, status graph, and Review semantics remain unchanged.