# todoing-openspec-consistency Specification

## ADDED Requirements

### Requirement: Unique Todoing–OpenSpec binding

The integration MUST maintain exactly one project-scoped openspec.change reference for each linked Todoing task and at most one task for each change ID. Todoing's project-scope uniqueness enforcement MUST be the authoritative duplicate guard. A hidden or locked task MUST NOT be treated as absent.

#### Scenario: Duplicate change binding
- GIVEN a change ID is already bound to a Todoing task
- WHEN another task attempts to bind the same project-scoped reference
- THEN the operation is rejected and no second active binding is created

#### Scenario: Locked task omitted from discovery
- GIVEN a matching task is locked and omitted from task.list
- WHEN the Orchestrator cannot determine whether the change is already bound
- THEN it does not create a replacement task and reports the unresolved binding

### Requirement: Cross-system state reconciliation

Before starting, resuming, completing, or recovering a linked task, the Orchestrator MUST reconcile Todoing task state, the OpenSpec change/archive state, and Git state. Todoing remains the source of task status/outcome; OpenSpec remains the source of specification/archive state; Git remains the source of commit/branch state.

#### Scenario: Active task has no change directory
- GIVEN a non-terminal Todoing task references an OpenSpec change
- WHEN the referenced change directory is missing and is not in the archive
- THEN the Orchestrator stops and reports an orphaned task without creating a replacement change

#### Scenario: Archived change has non-terminal task
- GIVEN the referenced OpenSpec change is archived
- WHEN the linked Todoing task is not in a documented completion/recovery window
- THEN the Orchestrator stops and reports the inconsistent task/change states

#### Scenario: Terminal task consistency
- GIVEN a Todoing task has outcome completed or cancelled
- WHEN terminal state is verified
- THEN the corresponding OpenSpec archive state, Git evidence, final commit marker where applicable, and lock release satisfy the lifecycle contract

### Requirement: Recovery is state-based

After any interrupted cross-system operation, the Orchestrator MUST inspect actual Todoing, OpenSpec, and Git state before resuming. It MUST execute only missing steps with proven preconditions and MUST NOT blindly repeat non-idempotent operations.

#### Scenario: Interruption after archive
- GIVEN OpenSpec archive succeeded but Git merge did not
- WHEN the Orchestrator resumes
- THEN it verifies the archived change and performs only the remaining Git and Todoing steps

#### Scenario: Lost completion response
- GIVEN the completion response was lost
- WHEN the Orchestrator resumes
- THEN it reads the task outcome, final commit marker, and lock state before deciding whether any operation remains

#### Scenario: Unknown state
- GIVEN observed state does not match a documented recovery case
- WHEN reconciliation runs
- THEN it stops without deleting, recreating, or force-changing any artifact

### Requirement: Installed Todoing compatibility

The integration MUST verify required API behavior before using an installed Todoing binary. A semantic version string alone MUST NOT be treated as proof that required operations are available. Mutating compatibility probes MUST run only in a disposable temporary project and store.

#### Scenario: Incompatible binary
- GIVEN an installed binary lacks a required operation or response field
- WHEN the disposable compatibility probe runs
- THEN the integration stops before touching the user's real Todoing store

#### Scenario: Compatible binary
- GIVEN the disposable probe completes the required API lifecycle
- WHEN the probe verifies the resulting store
- THEN the binary is accepted for the current integration session

### Requirement: Reproducible Todoing source baseline

CI MUST build Todoing from the exact pinned commit 6acca6087fbd4b39ad0dcd5f12db52dc4d84b163 until a reviewed change explicitly advances the pin. A candidate update MUST be a descendant and MUST pass the complete integration acceptance suite before becoming the new pin.

#### Scenario: Todoing branch advances
- GIVEN the Todoing feature branch advances beyond the pinned commit
- WHEN Manifest CI runs
- THEN it continues to build the pinned commit and does not silently follow the branch head

#### Scenario: Pin update candidate
- GIVEN a candidate Todoing descendant is proposed
- WHEN the candidate is tested
- THEN the full Windows/Linux acceptance suite passes before the pin is changed

### Requirement: Cross-platform integration acceptance

The real Todoing/OpenSpec acceptance lifecycle MUST run on Windows and Linux in isolated temporary projects. Tests MUST cover duplicate binding, active/archived state reconciliation, completion, cancellation, snapshot/restore, and recovery at documented cross-system interruption points.

#### Scenario: Platform acceptance
- GIVEN CI runs on a supported Windows or Linux runner
- WHEN the integration acceptance suite executes
- THEN all scenarios pass without accessing user project data or modifying external repositories
