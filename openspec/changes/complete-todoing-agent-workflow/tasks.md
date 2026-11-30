# Tasks: complete-todoing-agent-workflow

## 1. Runbook

- [x] fr-1.1-document-todoing-only-lifecycle
  Add a complete standalone Todoing task lifecycle for the configuration where
  Todoing is enabled and OpenSpec is disabled. Cover discovery, duplicate avoidance,
  task granularity, user approval, dependencies, execution, review, completion,
  cancellation, and recovery in RU and EN runbooks.
  Stop: both language editions define the same lifecycle and do not require OpenSpec.

- [x] fr-1.2-document-compatible-api-build
  Pin the tested Todoing source baseline and state that public main lacks the
  extension operations required by the full workflow.
  Stop: the source commit used by Manifest acceptance CI is documented.

- [x] fr-1.3-correct-json-api-invocation
  Document the actual CLI form todoing --json api and remove the reversed form.
  Stop: RU/EN runbooks and bootstrap reference use the supported argument order.

## 2. Acceptance

- [x] fr-2.1-add-todoing-only-api-scenario
  Add a separate temporary project with no openspec/ directory and exercise
  task creation, listing, dependency add/list/remove, approval baseline, lock,
  update, Review, final commit, completion, and release without OpenSpec operations.
  Stop: the acceptance test asserts the task is completed with no external
  references and no OpenSpec directory.

- [x] fr-2.2-add-runbook-regression-checks
  Extend the bilingual runbook test to check Todoing-only instructions, API command
  syntax, and the absence of OpenSpec archive commands from the Todoing-only section.
  Stop: static checks cover both language editions.

## 3. Environment verification

- [x] fr-3.1-run-ci-acceptance
  Confirm the GitHub Actions run for this change passes against the pinned Todoing
  build. Evidence: Todoing Manifest Acceptance #290, run 46492919109, commit
  8be904a190c720ebe2ad206ac014d409f5a5905a.
  Stop: acceptance workflow reports success.

- [x] fr-3.2-verify-role-access-boundary
  Verify and report whether role-agent access is technically enforced. Current
  Manifest configuration does not provision restricted custom subagent profiles.
  Official ZCode documentation states that general-purpose inherits every tool,
  while custom subagents can use explicit tool allowlists. Therefore direct Todoing
  CLI access is not technically denied by the current Manifest workflow; actor_id
  and prompt instructions are not authentication. The user's local subagent settings
  have not been inspected.
  Stop: the unenforced boundary and evidence are explicitly recorded.
