# Tasks: harden-todoing-openspec-consistency

## 1. Contract and reconciliation

- [ ] FR 1.1 document the cross-system state matrix
  In openspec/changes/harden-todoing-openspec-consistency/design.md, add the valid state matrix for Todoing status/outcome, OpenSpec active/archive state, Git merge/final SHA, and lock state.
  Stop: every lifecycle and recovery state has one unambiguous classification.

- [ ] FR 1.2 define duplicate and orphan handling
  In openspec/changes/harden-todoing-openspec-consistency/specs/todoing-openspec-consistency/spec.md, specify project-scoped reference checks, locked-task ambiguity, orphan detection, and non-destructive stop behavior.
  Stop: no recovery path silently creates or deletes a task/change.

## 2. Compatibility and acceptance

- [ ] FR 2.1 add disposable installed-binary compatibility probe
  Extend scripts/resolve-todoing.py and scripts/resolve-todoing.sh; add scripts/test-todoing-compatibility.py. Test required API behavior in a temporary project/store only.
  Stop: incompatible binaries fail before any real-store operation.

- [ ] FR 2.2 expand integration acceptance scenarios
  Extend scripts/test-todoing-acceptance.py with duplicate binding, orphan/mismatch detection, and injected interruption/recovery cases.
  Stop: every new spec scenario has a deterministic assertion.

- [ ] FR 2.3 run Todoing acceptance on Windows and Linux
  Update .github/workflows/todoing-acceptance.yml to build the pinned Todoing commit and run the same acceptance suite on both platforms.
  Stop: both matrix jobs pass.

- [ ] FR 2.4 preserve immutable Todoing source pin
  Update docs/architecture/todoing-contract.ru.md and skills/manifest-init/references/todoing-bootstrap.md with the verified-descendant update procedure. Keep the exact pinned SHA until a reviewed update passes acceptance.
  Stop: CI checkout remains pinned and never follows branch head implicitly.

## 3. Verification

- [ ] FR 3.1 validate all OpenSpec changes/specs
  Run openspec validate --all through .github/workflows/openspec-validation.yml on Windows and Linux.
  Stop: validation passes without new errors.

- [ ] FR 3.2 verify isolated recovery evidence
  Add openspec/changes/harden-todoing-openspec-consistency/verify.md with CI run, tested Todoing SHA, platforms, and interruption scenarios.
  Stop: evidence is linked from the change verification record.
