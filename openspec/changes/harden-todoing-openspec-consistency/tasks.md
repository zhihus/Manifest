# Tasks: harden-todoing-openspec-consistency

## 1. Contract and reconciliation

- [ ] FR 1.1 document the cross-system state matrix
  Define valid combinations of Todoing status/outcome, OpenSpec active/archive state, Git merge/final SHA, and lock state.
  Stop: every lifecycle and recovery state has one unambiguous classification.

- [ ] FR 1.2 define duplicate and orphan handling
  Specify project-scoped reference checks, locked-task ambiguity, orphan detection, and non-destructive stop behavior.
  Stop: no recovery path silently creates or deletes a task/change.

## 2. Compatibility and acceptance

- [ ] FR 2.1 add disposable installed-binary compatibility probe
  Test the required API operations in a temporary project/store; do not access the user's real store.
  Stop: incompatible binaries fail before any real-store operation.

- [ ] FR 2.2 expand integration acceptance scenarios
  Extend scripts/test-todoing-acceptance.py with duplicate binding, orphan/mismatch detection, and injected interruption/recovery cases.
  Stop: every new spec scenario has a deterministic assertion.

- [ ] FR 2.3 run Todoing acceptance on Windows and Linux
  Update .github/workflows/todoing-acceptance.yml to build the pinned Todoing commit and run the same acceptance suite on both platforms.
  Stop: both matrix jobs pass.

- [ ] FR 2.4 preserve immutable Todoing source pin
  Keep the exact pinned SHA; document the verified-descendant update procedure and test it without moving the pin.
  Stop: CI checkout remains pinned and rejects implicit branch-head tracking.

## 3. Verification

- [ ] FR 3.1 validate all OpenSpec changes/specs
  Run current OpenSpec validation in CI on Windows and Linux.
  Stop: validation passes without new errors.

- [ ] FR 3.2 verify isolated recovery evidence
  Record CI run, tested Todoing SHA, platforms, and each interruption scenario.
  Stop: evidence is linked from the change verification record.
