# Design

## Context

See proposal.md for motivation. The relevant current state:

- `manifest-hook-configuration` defines the group/hook/dependency model,
  validation, and atomic synchronization of the effective hook set into native
  ZCode workspace hooks (`.zcode/config.json`).
- `manifest-hook-dispatch` is the dispatcher that resolves a stable hook ID
  against the validated Manifest catalog, constrains handler paths to the
  approved hook root, passes ZCode stdin to the handler without shell
  interpolation, enforces a timeout, validates output, and propagates exit
  status. It is implemented in Perl with core `JSON::PP` and introduces no new
  runtime package.
- The unified settings file is `.manifest/settings.yaml` (with
  `.manifest/settings.yaml.sha256`). Its sections are `format_version`,
  `project`, `components`, `context_files`, `checks`, and `hooks`. The
  architecture rule is: do not add new Manifest settings files and do not
  duplicate one setting across several files.
- The design source of truth is
  `docs/architecture/agent-dangerous-actions-protection.ru.md` (v1.0.0, draft).
  Its Appendix A is a *reference* prototype (a ZCode plugin with a custom
  panel) and is explicitly not an architectural dependency. This design follows
  the established decision to use native workspace hooks + dispatcher, not a
  plugin.
- The project is type `doc`: rules and configuration are described in documents;
  local install/check scripts execute them in a connected project.

## ZCode hook contract (verified against the installed ZCode bundle)

- Exactly seven hook events are supported: `SessionStart`, `UserPromptSubmit`,
  `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`,
  `Stop`. `PreToolUse` is the interception point before a tool executes.
- The matcher is a case-sensitive regular expression tested against the tool
  name (e.g. `Bash|Write|Edit`); an omitted matcher matches all tools; an
  invalid regex never matches. Aliases: `Task` ↔ `Agent`, `Write`/`Edit` ←
  `ApplyPatch`.
- Hook output is parsed as a **strict JSON schema — any extra key fails
  validation**. For `PreToolUse` the relevant output is a `hookSpecificOutput`
  object that MUST include `hookEventName: "PreToolUse"` (a mismatch raises a
  "Hook returned wrong event name" error) and MAY include:
  - `permissionDecision`: one of `allow`, `ask`, `deny`;
  - `permissionDecisionReason`: a string, delivered to the agent as the refusal
    reason;
  - `additionalContext`: a string, injected into the conversation;
  - `updatedInput`: a rewritten input (optional).
- Exit codes: `0` passes, `2` blocks (a deny for `PreToolUse`), any other
  non-zero raises an error. A top-level `systemMessage` field delivers a system
  message to the agent.

## Goals / Non-Goals

**Goals:**
- Define a dangerous-actions policy (categories, pattern rules, and a refusal
  message) stored in `.manifest/settings.yaml` under the `dangerous_actions`
  hook group's `policy`.
- Implement a `PreToolUse` interception handler that reads the policy from
  `.manifest/settings.yaml` (line-based), evaluates a tool call against the
  category patterns, and returns a strict JSON decision (`allow` or `deny` with
  the configured message).
- Register the handler as a new `dangerous_actions` hook group inside `hooks:`,
  reusing the existing group/hook/dependency model and dispatcher.
- Extend the `hooks:` validator to check the `policy` field.
- Fail closed: on a read error, malformed policy, or handler timeout the call
  is denied with a safe diagnostic message.

**Non-Goals:**
- The user-confirmation flow (`ask` decision, user prompt, call-bound
  confirmation, confirmation timeout).
- Git-level interception and `context-files-guard` integration (stage 4).
- The audit journal (stage 5).
- Semantic analysis of intent beyond pattern rules.
- Rewriting the tool-call input (`updatedInput`).
- A standalone plugin, a custom confirmation panel, or a background
  service/daemon.

## Decisions

1. **Reuse the native workspace-hook + dispatcher stack; do not create a
   plugin.** The interception handler is a handler script under the approved
   hook root, registered as a `PreToolUse` hook and invoked by
   `manifest-hook-dispatch`. This follows the established decision in
   `manifest-hook-configuration` (native workspace hooks, not a plugin) and
   keeps a single enforcement path. *Alternative considered:* the Appendix A
   plugin (`plugin.json` + `hooks.json` + `check.mjs` + `server.mjs` +
   `panel.html`). Rejected because it introduces a second, parallel hook
   manager and a plugin dependency that Manifest does not own.

2. **Store the policy inside the `dangerous_actions` hook group's `policy`
   field in `.manifest/settings.yaml`.** The group is registered in `hooks:`
   with the existing group/hook model. The group carries `enabled`; its single
   hook carries `enabled`, `event: PreToolUse`, `matcher`, and the new
   `policy` field. `policy` holds the categories (each with one or more
   patterns), and the refusal message. The policy is stored only in
   `.manifest/settings.yaml`; it is NOT written to `.zcode/config.json` and is
   not duplicated in the handler. *Alternative considered:* a separate
   top-level `dangerous_actions:` section. Rejected because it would create a
   second settings location and violate the "single settings file, no
   duplication" rule. *Alternative considered:* a separate policy file. Rejected
   because it would add a new Manifest settings file.

3. **Implement the interception handler in Perl with core `JSON::PP`,**
   consistent with the existing dispatcher and introducing no new runtime
   package. The handler reads the full tool call from stdin (JSON: `tool_name`,
   `tool_input`), reads the `dangerous_actions` policy from
   `.manifest/settings.yaml` using a line-based parser (no YAML module,
   consistent with the existing `hooks:` validator), evaluates the `tool_input`
   against the category patterns, and writes a strict JSON `hookSpecificOutput`
   to stdout. Because the output schema is strict, the handler emits only the
   supported fields and MUST include `hookEventName: "PreToolUse"`. On no match
   it returns `allow`; on a match it returns `deny` with the configured refusal
   message.

4. **The handler is a blocking `PreToolUse` entry with `onError: "deny"`.**
   This makes the interception fail closed: if the handler errors or times out,
   ZCode denies the call rather than executing it. This matches the spec's
   safe-failure requirement and the existing dispatcher's blocking semantics.

5. **Extend the `hooks:` validator to check the `policy` field.** The existing
   `hooks:` validator parses `enabled`, `event`, `matcher`, and `depends_on`.
   It is extended to parse and validate the `policy` field of the
   `dangerous_actions` hook: structure, required fields (categories, patterns,
   message), non-empty patterns, and a non-empty message. Invalid values fail
   with the exact path and reason and are never coerced. The validator runs
   before any file is written. *Alternative considered:* a separate top-level
   validator for `dangerous_actions`. Rejected because the policy lives inside
   `hooks:` and a separate validator would split the validation of one section.

6. **The only switch that enables the protection is the hook's `enabled` flag
   in `hooks:`.** No second switch is introduced. The group is disabled by
   default; the user explicitly enables it (explicit migration, per the existing
   hook-configuration migration rule). When enabled, the dispatcher invokes the
   handler on `PreToolUse`; when disabled, the hook is not registered and the
   handler does not run.

## Risks / Trade-offs

- [Pattern-based detection has false positives and false negatives] → The
  policy is user-configurable; the category set is a starting point, not a
  fixed default. Users tune patterns per project.
- [The synchronous check must be fast] → Pattern matching over `tool_input` is
  lightweight; no semantic analysis is performed at check time. Reading the
  policy from `.manifest/settings.yaml` is a small line-based scan.
- [A strict output schema means a handler bug can silently drop the hook
  effect] → The handler emits only supported fields (including
  `hookEventName: "PreToolUse"`) and is covered by protocol fixtures (allow,
  deny, timeout, malformed input/output, malformed policy).
- [The line-based policy parser must be robust] → The parser is constrained to
  the known `policy` shape and fails closed (deny) on any parse error, so a
  malformed policy never allows a dangerous call.
- [The handler must locate `.manifest/settings.yaml` at runtime] → The handler
  reads the settings file relative to the project root (the working directory
  ZCode provides), consistent with how the dispatcher and existing handlers
  resolve project paths. If the file is absent or unreadable, the handler
  fails closed.

## Migration Plan

1. Add the `dangerous_actions` group (with its `policy` field) to the Manifest
   configuration model and extend the `hooks:` validator to check it.
2. Ship the interception handler under the approved hook root.
3. The group is disabled by default; the user explicitly enables it (explicit
   migration, per the existing hook-configuration migration rule).
4. Rollback: disable the `dangerous_actions` group; the configuration and
   checksum revert to the prior effective state without touching unrelated
   values.

## Open Questions

- The exact category set, patterns, and the default refusal message are fixed
  when the policy is authored (stage 1); this design does not hard-code them.
- The audit composition (what interception events are recorded and where) is
  deferred to stage 5 and does not change this design.