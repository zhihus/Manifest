# Align manifest-init with the integrated Todoing/OpenSpec workflow

## Why

The distributed `manifest-init` skill still describes a Todoing-only runtime,
treats Todoing/OpenSpec coordination as a frozen stage, and initializes new
projects with OpenSpec disabled. This contradicts the current Manifest
architecture: project changes are tracked in Todoing and specified in OpenSpec
as one linked global task/change.

The skill must teach the agreed integrated workflow and must not silently fall
back to a Todoing-only or OpenSpec-only process.

## What Changes

- Enable Todoing and OpenSpec by default for newly initialized projects.
- Preserve existing configurations byte-for-byte; defaults apply only to new
  connections and explicit user-selected overrides.
- Replace the Todoing-only runtime branch in `manifest-init` with the integrated
  Todoing/OpenSpec task lifecycle.
- Align bootstrap, skill README, bilingual runbooks, and regression tests.
- Keep Todoing API compatibility, approval, lock custody, Review, completion,
  cancellation, and recovery safeguards.

## Capabilities

### Modified

- `manifest-init`: component defaults and runtime workflow.
- `manifest-todoing-runbook`: one linked Todoing task and OpenSpec change.
- `manifest-feature-settings`: enabled-by-default integrated components.
