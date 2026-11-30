## 1. Configuration contract

- [x] FR 1.1 Define the Manifest hook configuration model, explicit migration, independent switches, and dependency semantics.
- [x] FR 1.2 Specify the supported ZCode event/matcher/process-runner structure, ownership identity, atomic synchronization, dispatcher boundary, and init/update lifecycle.
- [x] FR 1.4 Guarantee independent group/hook switches: changing one switch preserves every other configured switch; dependency-driven effective-state changes never mutate stored values; cancellation leaves the configuration unchanged. Add regression tests.
- [x] FR 1.3 Align RU/EN architecture docs and installer instructions with the normative spec; remove unsupported custom ZCode metadata fields and document Trust plus reload behavior.

## 2. Validation and effective state

- [x] FR 2.1 Implement strict YAML validation: explicit booleans, valid/unique IDs, supported events/runners, valid non-empty matcher values, and actionable errors. Invalid input must never be coerced or silently skipped.
- [x] FR 2.2 Implement dependency DAG validation and deterministic effective-state resolution. Test unknown IDs, duplicates, cycles, disabled prerequisites, recursive dependents, and cross-group dependencies.
- [x] FR 2.3 Preserve format_version 1 configurations without hook settings byte-for-byte; implement explicit checksum-safe migration and tests proving unrelated values remain unchanged.

## 3. ZCode synchronization

- [x] FR 3.1 Generate the documented ZCode schema: object-valued `hooks.events`, event-keyed matcher-group arrays, nested `hooks` arrays, supported process-runner fields, preserved matchers, and `on_error` to `onError` mapping.
- [x] FR 3.2 Implement strict Manifest ownership detection using the dispatcher command plus stable hook-ID argument. Preserve all foreign entries; reject ambiguous/partial ownership matches and unsupported structures.
- [x] FR 3.3 Make writes atomic and idempotent. Validate source, existing JSON, and serialized output; replace safely on Windows and Linux; prove original bytes survive every injected failure.
- [x] FR 3.4 Preserve an existing global `hooks.enabled: false`; never claim hooks are active while the global switch is off.

## 4. Dispatcher and lifecycle

- [x] FR 4.1 Implement `manifest-hook-dispatch`: resolve only catalog IDs, constrain handler paths to the approved root, pass JSON stdin without shell interpolation, validate output, enforce timeout, and propagate exit status.
- [x] FR 4.2 Add protocol fixtures for allow, explicit deny, timeout, non-zero exit, malformed input/output, unknown hook ID, and unsafe handler path. Verify blocking hooks generate `onError: "deny"`.
- [x] FR 4.3 Integrate validation/synchronization into explicit Manifest init/update and an explicit sync command. Ensure idempotence, migration handling, and no daemon/background process.

## 5. Verification and acceptance

- [x] FR 5.1 Add regression tests for foreign-hook preservation, repeated sync, matcher grouping, per-hook enable/disable, malformed YAML/JSON, ownership collisions, atomic-write failures, and init/update.
- [ ] FR 5.2 Run the complete relevant test suite on Windows and Linux; run OpenSpec validation and repository CI checks. Fix all failures before marking tasks complete.
- [ ] FR 5.3 Verify against current official ZCode documentation and an installed supported ZCode version, including Trust approval and `/reload`. Record version and observed results; do not infer runtime success from generated JSON alone.

## Acceptance gate

Do not mark this change complete until all tasks above are checked, all tests actually ran successfully on both operating systems, no user-owned ZCode entries are changed, and the final diff contains no secrets or temporary/local artifacts.
