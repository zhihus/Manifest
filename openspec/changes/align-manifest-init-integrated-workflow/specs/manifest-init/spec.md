# Spec Delta: manifest-init integrated task workflow

## MODIFIED Requirements

### Requirement: Component defaults and independence

New configuration MUST enable both Todoing and OpenSpec by default. Both
component switches remain independent. It MUST define a separate boolean
switch for each supported context file, all disabled by default. All seven
optional controls remain disabled by default.

#### Scenario: Default switches

- WHEN a new configuration is generated without component overrides
- THEN Todoing and OpenSpec are enabled
- AND every context-file switch is disabled
- AND workflow_preflight, git_hooks, git_checks, openspec_validation, tests,
  review_gate, and additional_gates are disabled

## ADDED Requirements

### Requirement: Integrated Todoing and OpenSpec workflow

Every ordinary project change MUST use both Todoing and OpenSpec. Todoing is
the source of task status, outcome, versions, history, dependencies, Reviews,
and locks. OpenSpec is the source of requirements, scenarios, design when
needed, and FR decomposition. Git is the source of code and commits.

#### Scenario: Both components are required

- WHEN either Todoing or OpenSpec is disabled, missing, or incompatible
- THEN the agent stops before modifying project files
- AND reports the exact prerequisite
- AND does not fall back to a single-component workflow

#### Scenario: One task maps to one change

- WHEN the Analyst and user prepare an independently meaningful project task
- THEN exactly one Todoing task is created in `backlog`
- AND exactly one OpenSpec change is created with the matching change ID
- AND Todoing stores one project-scoped `openspec.change` reference
- AND FR items remain inside OpenSpec `tasks.md`, not separate Todoing tasks

#### Scenario: Avoid duplicate tasks

- GIVEN an active or locked task may already represent the requested outcome
- WHEN the Analyst checks Todoing before creating a task
- THEN the existing task is reused or the uncertainty is resolved
- AND a duplicate is not created merely because a locked task is absent from the visible list

#### Scenario: User approval gate

- GIVEN the task and OpenSpec change are being prepared in `backlog`
- WHEN the user has not explicitly approved execution
- THEN the task remains in `backlog`
- AND no implementation is dispatched and no execution lock is acquired

#### Scenario: Independent Review and completion

- GIVEN implementation has been handed to an independent Reviewer
- WHEN the Reviewer approves the exact task version
- THEN Todoing moves through `review` to `verified`
- AND only the Orchestrator completes the task after OpenSpec archive, Git merge,
  and final commit marker are recorded

#### Scenario: User-approved cancellation

- GIVEN the user explicitly approves cancellation
- WHEN the Orchestrator cancels the linked task
- THEN Todoing records outcome `cancelled`
- AND the OpenSpec change is archived without merging its delta into permanent specs

### Requirement: OpenSpec scaffolding is added non-destructively

When OpenSpec is enabled, Manifest MUST create the required OpenSpec directory
structure and add its approved configuration template only when the target is
absent. It MUST preserve existing OpenSpec data.

#### Scenario: New OpenSpec connection

- GIVEN OpenSpec is enabled and no OpenSpec files exist
- WHEN Manifest initializes the connection
- THEN it creates `openspec/specs/` and `openspec/changes/`
- AND adds the approved `openspec/config.yaml` template
- AND does not install a second set of OpenSpec agent skills

#### Scenario: Existing OpenSpec connection

- GIVEN an OpenSpec directory or configuration already exists
- WHEN Manifest initializes the connection
- THEN existing files remain byte-identical
- AND missing required directories may be added
- AND invalid or conflicting paths are reported without overwriting user data

### Requirement: Agent skill provides the integrated runtime workflow

The distributed `manifest-init` skill MUST select the integrated Todoing/OpenSpec
workflow for ordinary project changes. It MUST NOT describe coordination as a
frozen stage or expose a Todoing-only fallback. It MUST NOT require project
context files to be copied or enabled.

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

### Requirement: Test-first preparation for code changes

For code changes, the Tester MUST prepare tests from the OpenSpec specification
before implementation begins. The optional `checks.tests.enabled` switch
controls automated test execution only; it MUST NOT disable test preparation.

#### Scenario: Code change uses TEST FIRST

- GIVEN an approved code change with executable requirements
- WHEN implementation is prepared
- THEN the Tester derives tests from the OpenSpec scenarios/properties first
- AND the Implementer receives those tests before writing implementation code

#### Scenario: Automated test execution is disabled

- GIVEN `checks.tests.enabled` is false
- WHEN the workflow reaches automated test execution
- THEN test commands are marked `SKIPPED`
- AND the Tester still prepares tests before implementation
- AND skipped execution is never reported as passed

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
- AND it does not claim workflow instructions are a security boundary
