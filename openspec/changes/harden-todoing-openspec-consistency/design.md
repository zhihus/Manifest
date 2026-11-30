# Design: Todoing–OpenSpec Consistency

## Existing contract

The archived integrate-todoing-workflow change remains normative for task identity, status transitions, lock custody, review, completion, cancellation, and recovery. This change strengthens verification; it does not replace Todoing as the source of task status or introduce a transaction across Todoing, OpenSpec, and Git.

## Decisions

1. **One-to-one binding.** One OpenSpec change ID maps to exactly one Todoing task through the project-scoped openspec.change external reference. Todoing's project-scope uniqueness constraint is the authoritative duplicate guard. Never infer absence from a task list that omits locked tasks.
2. **State ownership.** Todoing owns task status/outcome; OpenSpec owns change/archive/spec state; Git owns commit and branch state. Manifest reconciles these sources and does not maintain a second mutable status database.
3. **No distributed transaction.** Every cross-system operation is a saga step. After interruption, inspect all three systems and resume from observed state. Never blindly repeat non-idempotent operations or create a replacement task/change to conceal an orphan.
4. **Active-state invariant.** An active Todoing task must resolve to exactly one expected OpenSpec change directory, except during the documented archive/merge completion window. An archived change must not be treated as an active implementation target.
5. **Terminal-state invariant.** A completed task requires an archived/merged change, a verified final Git SHA recorded through task.commit.finalize, and a released lock. A cancelled task requires explicit user approval, a cancelled outcome, an archived change using --skip-specs, and a released lock. The external reference remains for audit.
6. **Compatibility.** CI builds the exact Todoing commit 6acca6087fbd4b39ad0dcd5f12db52dc4d84b163. This is a deliberate reproducibility pin, not a claim that it is the current Todoing branch head. The observed feature branch is a descendant 24 commits ahead; do not advance the pin merely because the branch moved. A new pin requires a verified descendant and a full acceptance pass.
7. **Installed binary preflight.** todoing version is necessary but not sufficient. Before using an existing binary, run a non-destructive compatibility probe in a disposable temporary project/store that exercises the required API surface. Never probe against the user's real store with mutating operations.
8. **Cross-platform acceptance.** Run the real Todoing build and isolated lifecycle acceptance on Windows and Linux. Keep OpenSpec validation on both platforms and the existing WSL2 regression coverage.

## Reconciliation algorithm

1. Read Todoing task/reference state, OpenSpec directory/archive state, and Git refs/merge state.
2. Classify the observed state against the lifecycle matrix in the spec.
3. Execute only the next missing step whose preconditions are proven.
4. If multiple tasks claim one change, a task has an unknown reference, or the state is not represented by the matrix, stop without destructive repair and report the exact conflicting IDs and states.
5. Record the observed state and completed recovery step before continuing.

## Out of scope

- Changing Todoing's storage model or API.
- Automatic deletion of orphan tasks or OpenSpec changes.
- Automatically advancing the pinned Todoing commit.
- Treating a final commit reference as proof of review or acceptance.
