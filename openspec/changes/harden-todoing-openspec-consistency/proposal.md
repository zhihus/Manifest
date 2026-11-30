# Proposal: Harden Todoing–OpenSpec Consistency

## Why

The archived integration change defines the intended Todoing/OpenSpec lifecycle, and the current acceptance workflow passes against a pinned Todoing build. However, the acceptance suite does not systematically exercise cross-store inconsistencies and interruption points. The pinned source commit is reproducible, but the locally installed binary's version string alone does not prove that it contains the required API operations.

## What Changes

- Define deterministic reconciliation across Todoing task state, OpenSpec change/archive state, and Git.
- Expand acceptance coverage for duplicate/orphan references, invalid state combinations, and interrupted lifecycle operations.
- Verify local binary compatibility through an isolated behavioral smoke test.
- Run the real integration acceptance suite on Windows and Linux.
- Keep the Todoing source pin immutable until a candidate descendant passes the full acceptance suite.

## Capabilities

### Added

- Cross-system Todoing/OpenSpec/Git consistency verification.
- Failure-injection acceptance for lifecycle recovery.
- Reproducible, cross-platform compatibility verification.
