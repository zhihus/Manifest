# Tasks

## 1. Policy and configuration model

- [ ] FR 1.1 Register the `dangerous_actions` hook group in the Manifest configuration model under `hooks:`: a `dangerous_actions` group (disabled by default) containing one hook with `enabled`, `event: PreToolUse`, a `matcher` for the tool names to intercept (e.g. `Bash|Write|Edit`), and a `policy` field. The `policy` field holds the categories (each with one or more patterns matched against `tool_input`) and the refusal message. Reuse the existing group/hook/dependency model; the group is enabled only by explicit user migration. Stop when the configuration model includes the group and the validator accepts it.
  Maps to scenarios: Intercept a tool call; Unmatched call passes
- [ ] FR 1.2 Extend the `hooks:` validator to parse and validate the `policy` field of the `dangerous_actions` hook: structure, required fields (categories, patterns, message), non-empty patterns, and a non-empty message. Invalid values fail with the exact path and reason and are never coerced; validation runs before any file is written. Stop when the validator accepts a valid policy and rejects each invalid variant (missing field, empty pattern, empty message) with an actionable error.
  Maps to scenarios: Policy category matches a tool call; Policy is not overridden by a prompt; Valid policy is accepted; Invalid policy is rejected

## 2. Interception handler

- [ ] FR 2.1 Implement the interception handler as a Perl script using core `JSON::PP` (no new runtime package) under the approved hook root. It reads the full tool call from stdin (JSON: `tool_name`, `tool_input`), reads the `dangerous_actions` policy from `.manifest/settings.yaml` using a line-based parser (no YAML module), evaluates `tool_input` against the category patterns, and writes a strict JSON `hookSpecificOutput` to stdout that MUST include `hookEventName: "PreToolUse"` and only the supported fields (`permissionDecision`, `permissionDecisionReason`). On no match it returns `permissionDecision: "allow"`; on a match it returns `permissionDecision: "deny"` with the configured refusal message. Stop when the handler returns the correct decision for a valid call and emits only supported fields including `hookEventName`.
  Maps to scenarios: Intercept a tool call; Unmatched call passes; Allow executes without confirmation; Deny blocks the call; Message is editable without touching the handler; Agent receives the outcome reason; System does not rewrite the call
- [ ] FR 2.2 Add protocol fixtures for the interception handler: allow (no match), deny (matched category), timeout (handler exceeds the dispatcher timeout), malformed input/output (non-JSON stdin, extra output key), and malformed policy (unreadable or unparseable `dangerous_actions` section). Verify each fixture produces the expected strict JSON decision or a fail-closed denial with a safe diagnostic message. Stop when all fixtures pass.
  Maps to scenarios: Allow executes without confirmation; Deny blocks the call; Handler error denies the call; Malformed policy denies the call

## 3. Integration and verification

- [ ] FR 3.1 Integrate the interception handler into the dispatcher lifecycle: register it during explicit Manifest init/update and by an explicit sync command; ensure idempotence (repeated sync leaves the configuration unchanged) and no daemon/background process. The `policy` field is NOT written to `.zcode/config.json`; only the dispatcher command and the stable hook-ID argument are registered. Stop when init/update installs the handler idempotently and the sync command is idempotent.
  Maps to scenarios: Intercept a tool call
- [ ] FR 3.2 Run the complete relevant test suite on Windows and Linux (handler fixtures, policy validation, dispatcher integration, configuration validation); run OpenSpec validation and repository CI checks. Fix all failures before marking complete. Stop when all tests pass on both operating systems and OpenSpec validation reports no errors.
  Maps to scenarios: Allow executes without confirmation; Deny blocks the call; Handler error denies the call; Malformed policy denies the call

## Acceptance gate

Do not mark this change complete until all tasks above are checked, the handler fixtures and policy-validation tests actually ran successfully on both operating systems, no user-owned ZCode entries are changed, and the final diff contains no secrets or temporary/local artifacts.