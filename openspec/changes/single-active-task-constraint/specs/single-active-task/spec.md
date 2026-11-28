# Configurable single-active-task policy

## Purpose

Define the optional Manifest policy controlling concurrency between
independent Todoing tasks.

## ADDED Requirements

### Requirement: Optional project-wide active-task limit

Manifest MUST support the optional boolean configuration key
`workflow.single_active_task.enabled` in `.manifest/manifest.yaml`.
When absent, it MUST be treated as `false`. Newly initialized projects MUST
write the key explicitly as `false`.

#### Scenario: Limit enabled

- **GIVEN** `workflow.single_active_task.enabled: true`
- **WHEN** the Main Orchestrator is about to start a new, distinct Todoing task
- **THEN** it MUST reconcile the project task inventory before dispatch
- **AND** it MUST NOT start the task if another task is active
- **AND** active statuses are `in_progress`, `review`, or `verified` with no terminal outcome
- **AND** it reports the blocking task

#### Scenario: Existing task continues through its workflow

- **GIVEN** one task is active and the project-wide limit is enabled
- **WHEN** the Main Orchestrator dispatches the next role or stage for that same task
- **THEN** it MAY continue the task under its existing lock
- **AND** it MUST NOT treat that handoff as starting a second task

#### Scenario: Limit disabled

- **GIVEN** the key is `false` or absent
- **WHEN** independent tasks are ready for execution
- **THEN** the Main Orchestrator MAY dispatch them concurrently
- **AND** it MAY assign them to different role agents
- **AND** each task MUST retain its own lock and lifecycle
- **AND** parallel task writers MUST use separate worktrees

#### Scenario: Unknown locked task or inconsistent inventory

- **GIVEN** the limit is enabled
- **WHEN** `store.info.task_count` does not equal the visible all-archive task count plus session-owned locked task count
- **THEN** the Main Orchestrator MUST stop dispatch
- **AND** report that it cannot verify the project-wide limit

#### Scenario: Task preparation is not execution

- **GIVEN** the limit is enabled and another task is active
- **WHEN** the Orchestrator creates a task in `backlog` or moves it to `ready`
- **THEN** this preparation is allowed
- **AND** it MUST NOT move the prepared task to `in_progress`

### Requirement: One Main Orchestrator per project

The project MUST have one Main Orchestrator as the sole Todoing API client
and lock-token custodian. Role agents MUST NOT call Todoing or receive lock
tokens. This permits centralized dispatch and task-state reconciliation.

#### Scenario: Role agents do not call Todoing

- **GIVEN** a project has one Main Orchestrator
- **WHEN** a role agent executes an assigned task
- **THEN** it MUST NOT call Todoing APIs
- **AND** it MUST NOT receive or manage a task lock token

### Requirement: Explicit enforcement boundary

Manifest MUST describe this as an Orchestrator policy check, not an atomic
project-wide mutex. It MUST NOT claim that per-task Todoing locks prevent
independent direct API clients from bypassing the Orchestrator.

#### Scenario: Direct API client bypasses Manifest

- **GIVEN** an independent client calls Todoing directly
- **WHEN** the Main Orchestrator checks the configured active-task limit
- **THEN** Manifest MUST NOT claim that the direct client is technically blocked
- **AND** it MUST state that the single-active-task guarantee depends on the
  sole-Orchestrator API-ownership rule.