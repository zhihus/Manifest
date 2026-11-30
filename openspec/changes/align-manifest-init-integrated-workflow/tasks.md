# Tasks: align-manifest-init-integrated-workflow

## 1. Installer defaults

- [x] fr-1.1-enable-openspec-by-default
  Change `skills/manifest-init/scripts/install.sh` so new projects default
  `components.openspec.enabled` to true while preserving the explicit
  `--openspec enabled|disabled` override. Verify that enabled projects receive
  `openspec/specs/`, `openspec/changes/`, and the config template, while disabled
  projects receive no OpenSpec scaffold. Update
  `skills/manifest-init/tests/test-install.sh` to assert both Todoing and
  OpenSpec default to true, and add an explicit-disabled case. Preserve
  existing-config immutability, checksum, context-file defaults, and optional
  check defaults.
  Stop: the installer regression test asserts both enabled defaults, explicit
  override behavior, and unchanged existing configuration bytes.
  Maps to scenarios: New project defaults; Explicit component selection; Existing configuration

## 2. Skill workflow

- [x] fr-2.1-replace-todoing-only-skill-mode
  Update `skills/manifest-init/SKILL.md` and
  `skills/manifest-init/README.md` to require both components for ordinary
  project changes, remove the frozen-stage branch, and load the integrated
  runtime reference. Preserve additive installation, checksum safety, user
  data preservation, and individually disabled context-file defaults.
  Stop: neither file describes Todoing-only runtime as supported and both
  identify the integrated workflow as the only ordinary project-change path.
  Maps to scenarios: Required components unavailable; Runtime task request

- [x] fr-2.2-rewrite-integrated-runtime-reference
  Replace `skills/manifest-init/references/todoing-agent-workflow.md` with
  the integrated task lifecycle: task discovery and duplicate avoidance,
  task/change ID mapping, external reference, backlog approval, baseline,
  dependency checks, lock custody, Review, completion, cancellation, and
  recovery. Update `todoing-bootstrap.md` to require both components and
  remove the obsolete standalone-mode statement. Align the OpenSpec config
  template so it does not direct agents to auto-upgrade or rerun init. Ensure
  the runtime reference preserves TEST FIRST for code and doc-only handling.
  Stop: reference and bootstrap describe the same integrated contract and do
  not permit project changes without both components.
  Maps to scenarios: One global task maps to one change; User approval is required; Task lifecycle and independent review; Successful completion; User-approved cancellation

## 3. Bilingual runbook

- [x] fr-3.1-align-bilingual-runbooks
  Update `workflow/README.ru.md` and `workflow/README.en.md`: both component
  defaults true; disabled component blocks ordinary project changes; remove
  the Todoing-only workflow branch; preserve lifecycle, API compatibility,
  lock, Review, archive, cancellation, and recovery rules. Make Tester
  preparation mandatory for code changes while keeping the tests switch limited
  to automated test execution. Remove the
  hardcoded single-active-task statement; do not introduce a new concurrency
  limit or account-identity rule in this change.
  Stop: RU/EN describe identical integrated behavior and contain no
  Todoing-only fallback or fixed concurrency limit.
  Maps to scenarios: New project defaults; Required components unavailable; One global task maps to one change

- [x] fr-3.2-update-runbook-regression-tests
  Update `scripts/test-todoing-runbook.sh` to require integrated workflow
  instructions and forbid stale Todoing-only/frozen-stage text. Preserve
  checks for API syntax, compatibility commit, status lifecycle, lock
  custody, completion/cancellation order, and recovery.
  Stop: static regression checks cover both languages and reject obsolete
  workflow paths.
  Maps to scenarios: Runtime task request; Honest enforcement boundary

## 4. OpenSpec contract and validation

- [x] fr-4.1-align-permanent-manifest-init-spec
  Add a MODIFIED/ADDED delta for the `manifest-init` capability under this
  change's `specs/manifest-init/spec.md`. Change the new-project OpenSpec
  default to true and define the integrated Todoing/OpenSpec workflow. Do not
  edit permanent specs before the change is archived; preserve existing
  configuration immutability and optional control/context-file defaults.
  Stop: permanent capability requirements match this change and the installer.
  Maps to scenarios: New project defaults; One global task maps to one change

- [x] fr-4.2-align-feature-settings-spec
  Add an ADDED requirement for `manifest-feature-settings` stating that
  ordinary project work requires both enabled and compatible components.
  Component defaults and independent switches are defined by the originating
  `configure-manifest-feature-switches` change; do not duplicate that contract.
  Stop: disabled-component blocking has an explicit scenario. Existing-config
  preservation remains specified by the manifest-init delta.
  Maps to scenarios: New project defaults; Required components unavailable; Existing configuration

- [x] fr-4.3-verify-the-change
  Run the installer and bilingual runbook regression tests, inspect the full
  diff, and validate this change with the OpenSpec CLI. Do not claim runtime
  hook enforcement or local Windows/WSL verification unless actually performed.
  Stop: change-scoped tests and OpenSpec validation pass; repository-wide
  pre-existing validation failures and unavailable environment checks are
  explicitly reported.
  Maps to scenarios: Existing configuration; Honest enforcement boundary

## Verification record

- GitHub Actions on Ubuntu: installer regression PASS.
- GitHub Actions on Ubuntu: bilingual integrated Todoing/OpenSpec runbook PASS.
- openspec validate align-manifest-init-integrated-workflow --type change: PASS.
- openspec validate --all: BLOCKED by five pre-existing items:
  add-manifest-init-skill, configure-manifest-feature-switches,
  configure-zcode-hook-groups, spec/init-connection-scenarios, and
  spec/manifest-init. The current change itself passes targeted validation.
- Windows and WSL tests were not run in this environment.

