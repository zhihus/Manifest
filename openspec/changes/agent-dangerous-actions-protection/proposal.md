# Proposal: Agent dangerous-actions protection

## Why

An AI agent working in a connected project can perform dangerous actions
through its tools — destructive file operations, writes to protected paths,
`curl … | sh`, outbound data transfer, and Git-history rewrites. Manifest has
no mechanism to intercept these calls before execution and tell the agent what
to do instead. This change defines that policy and implements the interception
mechanism as a ZCode `PreToolUse` hook handler, building on the existing
`manifest-hook-configuration` and `manifest-hook-dispatch` infrastructure that
is already implemented.

The source of truth for the design is
`docs/architecture/agent-dangerous-actions-protection.ru.md` (v1.0.0, draft).
This change implements the interception and denial stages (policy, interception,
and agent notification) and explicitly defers the user-confirmation flow, the
Git/`context-files-guard` integration, and the audit journal to follow-up work.

## What Changes

- Add a **dangerous-actions policy** stored in `.manifest/manifest.yaml` under
  the `dangerous_actions` hook group's `policy` field: a set of categories,
  each with one or more pattern rules (Perl-compatible regular expressions)
  matched against the canonical form of the tool call (`tool_name` and
  `tool_input`), and a single **refusal message**. The policy is
  user-configurable and cannot be overridden by an agent prompt. No second
  settings file is introduced.
- Add an **interception handler** invoked by the existing dispatcher on
  `PreToolUse`: it reads the full tool call from stdin, locates the project
  root by searching for `.manifest/manifest.yaml` (not by assuming the CWD is
  the root), reads the `dangerous_actions` policy from
  `.manifest/manifest.yaml` using a line-based parser, and evaluates the call
  against the category patterns (each pattern is tested against the canonical
  JSON of `{ tool_name, tool_input }`). It returns a strict JSON decision. On a
  match it returns `permissionDecision: "deny"` with the configured refusal
  message; on no match it returns `allow`. It is protected against oversized input and excessive matching time: stdin is
  read with a 1 MiB byte cap before JSON decoding, and the canonical match
  target is independently capped at 1 MiB before regex evaluation. A 1000 ms
  cumulative matching budget is checked between patterns; it cannot interrupt a
  regex already executing. The hook's `timeout_ms` (5000 ms) is the dispatcher-
  enforced hard backstop for a hung regex. Every limit fails closed. On a policy read/parse
  error or any bound violation it fails closed (deny with a safe diagnostic).
- The **refusal message is stored in the Manifest configuration** so it can be
  edited without touching the handler. The default message tells the agent that
  dangerous commands are prohibited and that, instead of deleting something in
  the project folder, it must move it to the `temp/` folder.
- **Extend the `hooks:` validator** to parse and check the `policy` field
  (structure, required fields, categories, patterns, message, and that every
  pattern is a valid regular expression). No separate top-level section or
  additional settings file is introduced.
- Register the handler as a new hook group in the Manifest hook configuration
  (a `dangerous_actions` group inside `hooks:`) with a single `PreToolUse`
  hook. The single user-facing switch that enables the protection is the
  **group switch** `dangerous_actions.enabled`; the hook's own `enabled` is a
  fixed internal `true` (not a second user switch). The handler is constrained
  to the approved hook root and invoked by the existing dispatcher. No new hook
  manager, no plugin, no daemon.

## Capabilities

- **New Capabilities**
  - `agent-dangerous-actions-protection` — the dangerous-actions policy, the
    `PreToolUse` interception handler, the deny-and-notify decision, and the
    configurable refusal message.

- **Modified Capabilities**
  - None. The new hook group is a configuration entry that reuses the existing
    `manifest-hook-configuration` model; no requirement of that capability
    changes.

## Impact

- New handler script (the interception handler) under the approved hook root,
  invoked by the existing `manifest-hook-dispatch` dispatcher.
- A new `dangerous_actions` hook group inside `hooks:` in
  `.manifest/manifest.yaml` (with its `policy` field: categories, patterns,
  refusal message), plus an extension of the `hooks:` validator to check it.
- Depends on the existing `manifest-hook-configuration` and
  `manifest-hook-dispatch` capabilities; does not modify them.

## Out of scope

- The user-confirmation flow (`ask` decision, user prompt, call-bound
  confirmation, confirmation timeout).
- Git-level interception and `context-files-guard` integration (stage 4).
- The audit journal (stage 5).
- Semantic analysis of intent beyond pattern rules.
- Rewriting the tool-call input (`updatedInput`).
- A standalone plugin or a background service.