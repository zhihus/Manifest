# Spec Delta: manifest-init integrated task workflow

## MODIFIED Requirements

### Requirement: Component defaults and independence

New project configuration MUST enable both Todoing and OpenSpec by default.
Their switches MUST remain independent. Context-file switches MUST remain
individually configurable and default to false. All optional control switches
MUST remain false by default.

#### Scenario: New project defaults

- WHEN a new project is initialized without component overrides
- THEN `components.todoing.enabled` is `true`
- AND `components.openspec.enabled` is `true`
- AND every context-file switch is `false`
- AND every optional control switch is `false`

#### Scenario: Explicit component selection

- WHEN the user explicitly selects a component state for a new project
- THEN the installer writes the selected boolean values
- AND does not change the other component switch implicitly

#### Scenario: Existing configuration

- WHEN a valid Manifest configuration already exists
- THEN initialization preserves the configuration and checksum byte-for-byte
- AND does not apply the new defaults or silently migrate the project

### Requirement: Integrated Todoing and OpenSpec workflow

Every ordinary project change MUST use both Todoing and OpenSpec. Todoing is the
source of truth for task status, outcome, versions, history, dependencies,
Reviews, and locks. OpenSpec is the source of requirements, scenarios, design
when needed, FR decomposition, and completion records. Git is the source of
code and commit history.

#### Scenario: Required components unavailable

- GIVEN either Todoing or OpenSpec is disabled, missing, or incompatible
- WHEN the agent is asked to make an ordinary project change
- THEN it stops before modifying project files
- AND reports the exact missing or disabled prerequisite
- AND does not fall back to Todoing-only or OpenSpec-only task management

#### Scenario: Initialize OpenSpec without duplicate agent skills

- GIVEN the OpenSpec CLI is available and the project has no `openspec/` path
- WHEN the connection procedure initializes OpenSpec
- THEN it runs `openspec init --tools none` from the project root
- AND it creates the OpenSpec structure/config without installing a second set of agent skills
- AND it does not overwrite existing project files

#### Scenario: Preserve an existing or partial OpenSpec directory

- GIVEN any `openspec/` path already exists
- WHEN the connection procedure inspects the project
- THEN it does not rerun `openspec init` automatically
- AND preserves existing files
- AND reports an incomplete or invalid OpenSpec setup as a blocker

#### Scenario: One global task maps to one change

- GIVEN the Analyst and user prepare an independently meaningful project task
- WHEN the linked workflow artifacts are created
- THEN exactly one Todoing task is created in `backlog`
- AND exactly one OpenSpec change is created with the matching change ID
- AND Todoing stores one project-scoped `openspec.change` external reference
- AND FR implementation items remain inside OpenSpec `tasks.md`, not separate Todoing tasks

#### Scenario: Avoid duplicate tasks

- GIVEN an active or locked task may already represent the requested outcome
- WHEN the Analyst checks Todoing before creating a task
- THEN the existing task is reused or the uncertainty is resolved
- AND a duplicate is not created merely because a locked task is absent from the visible list

#### Scenario: User approval is required

- GIVEN the task and OpenSpec change are being prepared in `backlog`
- WHEN the user has not explicitly approved execution
- THEN the task remains in `backlog`
- AND no implementation is dispatched and no execution lock is acquired

#### Scenario: User approves execution

- GIVEN the user explicitly approves the prepared task
- WHEN the Orchestrator records the approval
- THEN only the user-authorized transition `backlog → ready` is performed
- AND the current task version is recorded through `task.version.approve`
- AND the OpenSpec change remains linked to the same Todoing task

#### Scenario: Task lifecycle and independent review

- GIVEN the user-approved task is ready and dependencies are complete
- WHEN the Orchestrator executes it
- THEN the Orchestrator acquires and retains the Todoing lock
- AND the task transitions through `in_progress`, `review`, and `verified`
- AND a reviewer other than the executor records the Review
- AND `changes_requested` returns the task to `in_progress` and increments `revision_count` once per Review record

#### Scenario: Successful completion

- GIVEN Review is approved and all acceptance checks pass
- WHEN the Orchestrator completes the task
- THEN it archives the OpenSpec change and merges the Git branch
- AND records the final merge SHA through `task.commit.finalize`
- AND transitions the task to `completed`
- AND releases the lock

#### Scenario: User-approved cancellation

- GIVEN the user explicitly confirms cancellation
- WHEN the Orchestrator cancels the task
- THEN it records `outcome=cancelled` through `task.cancel`
- AND archives the OpenSpec change with `--skip-specs`
- AND does not merge the change into permanent OpenSpec specifications
- AND releases the lock

### Requirement: Agent skill provides the integrated runtime workflow

The distributed `manifest-init` skill MUST select the integrated Todoing/OpenSpec
workflow for ordinary project changes. It MUST NOT describe Todoing/OpenSpec
coordination as a frozen stage or expose a Todoing-only fallback for project
changes. It MUST NOT require project context files to be copied or enabled.

#### Scenario: Runtime task request

- GIVEN the project is connected and both components are enabled and valid
- WHEN the user asks the agent to create, update, execute, review, complete, or cancel project work
- THEN the skill loads the integrated workflow reference
- AND does not rerun initialization for ordinary task management

#### Scenario: Context templates are disabled

- GIVEN context-file switches are disabled
- WHEN the skill performs task management
- THEN it uses its packaged references
- AND does not copy or enable project context files

### Requirement: Honest enforcement boundary

The skill MUST identify the Main Orchestrator as the only Todoing API client
and lock-token custodian. It MUST NOT claim that `actor_id`, prompts, or
instructions alone technically prevent direct Todoing CLI/API calls by role
agents. Any technical enforcement claim MUST be backed by an implemented and
verified runtime control.

#### Scenario: Runtime does not restrict direct CLI access

- GIVEN role agents can invoke the Todoing binary directly
- WHEN the skill describes the current trust boundary
- THEN it states that role isolation is procedural, not technically enforced
- AND it does not claim the workflow instructions are a security boundary
