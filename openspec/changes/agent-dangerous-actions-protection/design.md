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
- The unified settings file is `.manifest/manifest.yaml` (with
  `.manifest/manifest.yaml.checksum`). Its sections are `format_version`,
  `project`, `components`, `context_files`, `checks`, and `hooks`. The
  architecture rule is: do not add new Manifest settings files and do not
  duplicate one setting across several files. The policy is stored inside this
  single file; no second settings file is introduced.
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
  message) stored in `.manifest/manifest.yaml` under the `dangerous_actions`
  hook group's `policy`.
- Implement a `PreToolUse` interception handler that reads the policy from
  `.manifest/manifest.yaml` (line-based), evaluates a tool call against the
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
   field in `.manifest/manifest.yaml`.** The group is registered in `hooks:`
   with the existing group/hook model. The group carries `enabled`; its single
   hook carries `enabled`, `event: PreToolUse`, `matcher`, and the new
   `policy` field. `policy` holds the categories (each with one or more
   patterns), and the refusal message. The policy is stored only in
   `.manifest/manifest.yaml`; it is NOT written to `.zcode/config.json` and is
   not duplicated in the handler. *Alternative considered:* a separate
   top-level `dangerous_actions:` section. Rejected because it would create a
   second settings location and violate the "single settings file, no
   duplication" rule. *Alternative considered:* a separate policy file. Rejected
   because it would add a new Manifest settings file.

3. **Implement the interception handler in Perl with core `JSON::PP`,**
   consistent with the existing dispatcher and introducing no new runtime
   package. The handler reads the full tool call from stdin (JSON: `tool_name`,
   `tool_input`), reads the `dangerous_actions` policy from
   `.manifest/manifest.yaml` using a line-based parser (no YAML module,
   consistent with the existing `hooks:` validator), and evaluates the call
   against the category patterns. The match target is the canonical JSON
   serialization (core `JSON::PP`, `canonical`) of the object
   `{ tool_name, tool_input }`; each pattern is a Perl-compatible regular
   expression tested against that single string. A category matches if any of
   its patterns matches; the call is denied if any category matches. Because
   the output schema is strict, the handler emits only the supported fields and
   MUST include `hookEventName: "PreToolUse"`. On no match it returns `allow`;
   on a match it returns `deny` with the configured refusal message.

4. **The handler is a blocking `PreToolUse` entry with `onError: "deny"`.**
   This makes the interception fail closed at two layers. *Handler layer:* on
   any error the handler can detect (policy unreadable, policy unparseable,
   internal failure) the handler itself emits a `deny` decision with a safe
   diagnostic message and exits `2`. *Dispatcher + ZCode layer:* if the handler
   crashes, times out, or emits malformed output, the dispatcher returns a
   non-zero status (it never propagates an `allow`), and ZCode's
   `onError: "deny"` then denies the operation. Either way the dangerous call is
   blocked, never executed. This matches the spec's safe-failure requirement and
   the existing dispatcher's blocking semantics.

5. **Extend the `hooks:` validator to check the `policy` field.** The existing
   `hooks:` validator parses `enabled`, `event`, `matcher`, and `depends_on`.
   It is extended to parse and validate the `policy` field of the
   `dangerous_actions` hook: structure, required fields (categories, patterns,
   message), one or more categories, one or more patterns per category, a
   non-empty message, and — for every pattern — a compile check that it is a
   valid Perl-compatible regular expression (the same check the validator
   already applies to `matcher`). Invalid values fail with the exact path and
   reason and are never coerced. The validator runs before any file is written,
   so a malformed pattern is caught at configuration time, not at runtime.
   *Alternative considered:* a separate top-level validator for
   `dangerous_actions`. Rejected because the policy lives inside `hooks:` and a
   separate validator would split the validation of one section.

6. **The single user-facing switch for the protection is the group switch
   `dangerous_actions.enabled`.** The group has exactly one hook; that hook's
   `enabled` is a fixed internal `true` (an implementation detail, not a second
   user switch). The user toggles only the group. This satisfies the "one user
   switch" requirement without breaking the existing group/hook/dependency
   semantics: the effective state is still
   `group.enabled AND hook.enabled AND all(effective dependencies)`, and because
   the hook's `enabled` is fixed `true` and the hook has no dependencies, the
   effective state reduces to the group switch. The group is disabled by
   default; the user explicitly enables it (explicit migration, per the existing
   hook-configuration migration rule). When the group is enabled, the dispatcher
   invokes the handler on `PreToolUse`; when it is disabled, the hook is not
   registered and the handler does not run.

7. **The policy has a fixed, unambiguous format.** Under the
   `dangerous_actions` hook's `policy` field:

   ```yaml
   policy:
     message: "<refusal message delivered to the agent on deny>"
     categories:
       - id: <category-id>          # valid identifier, unique within the policy
         patterns:
           - "<perl-compatible regex>"
           - "<perl-compatible regex>"
   ```

   - `message` — a non-empty string; the refusal message delivered to the agent
     on a policy `deny`.
   - `categories` — a non-empty list. Each category has a unique `id` (a valid
     identifier) and a non-empty `patterns` list.
   - Every pattern is a Perl-compatible regular expression (the same family as
     the existing `matcher` field), validated at configuration time.
   - Matching: the handler builds the match target as the canonical JSON
     serialization of `{ tool_name, tool_input }` and tests each pattern against
     that single string. A category matches if any of its patterns matches; the
     call is denied if any category matches. This covers nested arguments
     (canonical JSON flattens them) with a single deterministic string and O(
     patterns × length) work — no per-field logic, no backtracking explosion.
     *Alternative considered:* per-field matching (test each `tool_input` key
     separately). Rejected because it is ambiguous about which fields to check
     and does not cover nested arguments uniformly.

8. **The handler locates the project root by searching for
   `.manifest/manifest.yaml`, not by assuming the CWD is the root.** Starting
   from the current working directory, the handler walks up the directory tree
   (bounded, stopping at the filesystem root) and takes the first directory that
   contains `.manifest/manifest.yaml` as the project root; it reads the policy
   from `<root>/.manifest/manifest.yaml`. If no ancestor contains
   `.manifest/manifest.yaml`, the handler fails closed (deny with a safe
   diagnostic). This makes the handler robust to being invoked from a
   subdirectory and never silently reads the wrong configuration.

9. **Message delivery uses the stdout protocol channel, never stderr.** Both
   the configured refusal message (normal `deny`) and the safe diagnostic
   message (error `deny`) are delivered to the agent through
   `hookSpecificOutput.permissionDecisionReason` in the protocol JSON the
   handler writes to stdout; the dispatcher passes stdout through unchanged and
   ZCode delivers `permissionDecisionReason` to the agent as the refusal reason.
   The handler's and dispatcher's stderr is for human/developer inspection only
   (it goes to ZCode's hook log) and is NEVER assumed to reach the agent. For
   unrecoverable failures the handler cannot catch (crash, timeout, malformed
   output), ZCode's `onError: "deny"` still blocks the operation; the agent
   receives ZCode's generic denial rather than a Manifest diagnostic, which is
   acceptable because the operation is still fail-closed.

10. **The settings file is protected from agent modification and its integrity
    is enforced by the Manifest checksum.** The policy lives in
    `.manifest/manifest.yaml`, which is already protected by the existing
    `manifest_config_write_guard` hook (it denies writes to `manifest.yaml` and
    `manifest.yaml.checksum`). The Manifest checksum
    (`.manifest/manifest.yaml.checksum`) is the integrity mechanism: the
    validator and synchronizer verify the checksum before acting, so a
    tampered policy is rejected rather than silently applied. The handler reads
    the policy but never writes it; an agent cannot override the policy by
    editing the file (the write guard blocks it) and cannot rely on a stale or
    tampered policy (the checksum catches it). No new protection mechanism is
    introduced — the existing write guard and checksum are reused.

11. **ReDoS and overload protection: bounded input, bounded time, fail closed.**
    A user-authored pattern is a Perl-compatible regular expression tested
    against the canonical JSON of `{ tool_name, tool_input }`; a crafted
    `tool_input` can trigger catastrophic backtracking (ReDoS) or simply make
    matching slow. The handler therefore enforces three bounds, each of which
    fails closed (`deny` with a safe diagnostic, never `allow`):

    - **Input size bound.** Before any pattern is evaluated, the handler
      computes the length of the canonical JSON match target. If it exceeds a
      fixed limit of **1 MiB (1048576 bytes)**, the handler denies the call
      immediately. This is a cheap first-line cap so a huge input is never even
      attempted against the patterns.
    - **Matching time budget.** The handler enforces a fixed total matching
      budget of **1000 ms** (wall clock, measured across the whole matching
      phase and checked between patterns). If the cumulative time exceeds the
      budget, the handler stops matching and denies the call. This catches
      cumulative slowness and a slow pattern that does return.
    - **Dispatcher process timeout (backstop).** A single pattern can hang
      *inside* the regex engine and never return control to the budget check,
      so the budget alone cannot bound it. The hook's `timeout_ms` is set to
      **5000 ms** (comfortably larger than the 1000 ms budget, so the budget
      fires first in the normal case). The existing dispatcher enforces
      `timeout_ms` and terminates the handler's entire process tree
      (`taskkill /T` on Windows, `kill` elsewhere), then returns a non-zero
      status; ZCode's `onError: "deny"` then denies the operation. This is the
      backstop that guarantees a single hung regex cannot block the hook beyond
      the configured timeout.

    Exceeding any bound — the size limit, the matching budget, or the dispatcher
    timeout — results in a `deny`, never an `allow`. The handler never emits
    `allow` on a bound violation, and the dispatcher never propagates an
    `allow` on a timeout. The bounds are fixed handler constants (not
    user-configurable), so the policy format is unchanged. *Alternative
    considered:* a per-pattern timeout via a separate process or signal.
    Rejected because it adds a runtime dependency and complexity; the three
    bounds above already guarantee fail-closed with only core Perl and the
    existing dispatcher.

## Risks / Trade-offs

- [Pattern-based detection has false positives and false negatives] → The
  policy is user-configurable; the category set is a starting point, not a
  fixed default. Users tune patterns per project.
- [The synchronous check must be fast] → Pattern matching over the canonical
  `{ tool_name, tool_input }` string is lightweight; no semantic analysis is
  performed at check time. Reading the policy from
  `.manifest/manifest.yaml` is a small line-based scan.
- [A strict output schema means a handler bug can silently drop the hook
  effect] → The handler emits only supported fields (including
  `hookEventName: "PreToolUse"`) and is covered by protocol fixtures (allow,
  deny, timeout, malformed input/output, malformed policy).
- [The line-based policy parser must be robust] → The parser is constrained to
  the known `policy` shape and fails closed (deny) on any parse error, so a
  malformed policy never allows a dangerous call.
- [The handler must locate `.manifest/manifest.yaml` at runtime] → The handler
  walks up from the CWD to find `.manifest/manifest.yaml` (Decision 8) rather
  than assuming the CWD is the project root. If no ancestor contains it, or the
  file is unreadable, the handler fails closed (deny with a safe diagnostic).
- [The match target is a serialized string, so a pattern can match JSON syntax]
  → Patterns are user-authored and tested against the canonical JSON of
  `{ tool_name, tool_input }`; authors can account for the JSON delimiters. The
  validator rejects invalid patterns at configuration time, so a broken pattern
  never reaches runtime.
- [A diagnostic message on error is only delivered when the handler can catch
  the error] → For unrecoverable failures (crash, timeout) ZCode's
  `onError: "deny"` still blocks the operation (fail-closed); the agent gets
  ZCode's generic denial rather than a Manifest diagnostic. This is acceptable
  because the dangerous call is still blocked.
- [A crafted `tool_input` can trigger ReDoS or slow matching] → The handler
  bounds the input (1 MiB size cap), bounds the matching time (1000 ms budget
  checked between patterns), and relies on the dispatcher's 5000 ms process
  timeout as the backstop for a single hung regex (Decision 11). Every bound
  fails closed (`deny`), so a slow or malicious input can never allow a
  dangerous call and cannot block the hook beyond the configured timeout.
- [The 1 MiB size cap can false-positive on a legitimate large write] → The
  cap is a first-line overload guard, not a policy rule; a legitimate large
  write that exceeds it is denied fail-closed, which is the safe default. The
  cap is a fixed constant, not a policy category, so it does not change what
  the policy matches.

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