# Spec Delta

## Purpose

Define the policy for protecting a connected project from dangerous actions
that an AI agent performs through its tools, and the interception mechanism
that decides `allow` / `deny` for each tool call before execution and delivers
the outcome to the agent.

## ADDED Requirements

### Requirement: Dangerous-actions policy

The system MUST define a dangerous-actions policy stored in the Manifest
configuration (`.manifest/manifest.yaml`) under the `dangerous_actions` hook
group's `policy`. The policy MUST contain a non-empty `message` and one or more
categories; each category MUST have a unique `id` and one or more patterns.
Each pattern MUST be a Perl-compatible regular expression. The policy MUST be
user-configurable and MUST take priority over agent instructions: a policy
decision MUST NOT be overridden by a prompt or by an agent instruction.

#### Scenario: Policy category matches a tool call

- **WHEN** a tool call matches a policy category pattern
- **THEN** the system denies the call
- **AND** the decision is independent of the agent's stated intent

#### Scenario: Policy is not overridden by a prompt

- **WHEN** a tool call matches a policy category and the agent's prompt requests the action
- **THEN** the system still denies the call
- **AND** the agent receives the configured refusal message

### Requirement: Pattern matching algorithm

The system MUST evaluate a tool call against the policy with a single,
deterministic algorithm. The match target MUST be the canonical JSON
serialization of the object `{ tool_name, tool_input }`. Each pattern MUST be
tested as a regular expression against that single string. A category MUST
match if any of its patterns matches the match target; the call MUST be denied
if any category matches, and allowed otherwise. The algorithm MUST cover nested
arguments (canonical JSON flattens them) and MUST NOT perform semantic
analysis of intent.

#### Scenario: Nested arguments are matched

- **WHEN** a tool call's `tool_input` contains a nested argument whose value matches a pattern
- **THEN** the canonical JSON of `{ tool_name, tool_input }` contains that value
- **AND** the pattern matches and the call is denied

#### Scenario: No category matches

- **WHEN** no pattern in any category matches the canonical JSON of the call
- **THEN** the system allows the call

### Requirement: PreToolUse interception

The system MUST intercept tool calls before their execution (the `PreToolUse`
point). For each intercepted call the system MUST read the full tool-call input
(tool name and arguments) and return exactly one decision: `allow` or `deny`.
The check and rule application MUST be synchronous and fast and MUST NOT wait on
the user.

#### Scenario: Intercept a tool call

- **WHEN** a tool call is about to execute
- **THEN** the system reads the tool name and arguments
- **AND** returns exactly one of `allow` or `deny`

#### Scenario: Unmatched call passes

- **WHEN** a tool call matches no policy category pattern
- **THEN** the system returns `allow`
- **AND** the call executes without user involvement

### Requirement: Allow decision

On an `allow` decision the system MUST permit the call automatically and return
it to the executor for execution. No user confirmation is required and no
refusal message is delivered.

#### Scenario: Allow executes without confirmation

- **WHEN** the system returns `allow` for a call
- **THEN** the call executes without user involvement
- **AND** no refusal message is presented

### Requirement: Deny decision

On a `deny` decision the system MUST reject the call by policy. The call MUST
NOT execute. The agent MUST receive the configured refusal message as the
refusal reason.

#### Scenario: Deny blocks the call

- **WHEN** the system returns `deny` for a call
- **THEN** the call does not execute
- **AND** the agent receives the configured refusal message

### Requirement: Configurable refusal message

The system MUST store the refusal message in the Manifest configuration
(`.manifest/manifest.yaml`) so it can be edited without modifying the handler.
The default message MUST tell the agent that dangerous commands are prohibited
and that, instead of deleting something in the project folder, it must move it
to the `temp/` folder.

#### Scenario: Message is editable without touching the handler

- **WHEN** the user edits the refusal message in `.manifest/manifest.yaml`
- **THEN** the next denied call delivers the edited message
- **AND** the handler code is unchanged

### Requirement: Policy validation

The system MUST validate the `dangerous_actions` policy as part of the Manifest
settings validation, before any file is written. It MUST check the policy
structure, required fields, one or more categories, one or more patterns per
category, a non-empty message, and that every pattern is a valid regular
expression. Invalid values MUST fail with the exact path and reason and MUST
NOT be coerced.

#### Scenario: Valid policy is accepted

- **WHEN** the `dangerous_actions` policy has a valid structure, one or more
  categories with non-empty valid patterns, and a non-empty message
- **THEN** the settings validation passes

#### Scenario: Invalid policy is rejected

- **WHEN** the `dangerous_actions` policy has a missing field, an empty pattern,
  an invalid regular expression, or an empty message
- **THEN** the settings validation fails with the exact path and reason
- **AND** no file is written

### Requirement: Agent notification

The system MUST deliver the outcome of each decision to the agent through the
stdout protocol channel: on `deny` the handler MUST write a protocol JSON with
`hookSpecificOutput.permissionDecisionReason` set to the message, and the
agent MUST receive that message as the refusal reason. The system MUST NOT
rely on stderr to deliver a message to the agent (stderr is for human/developer
diagnostics only). The system MUST NOT rewrite the agent's intent: it can only
deny or pass a call; it MUST NOT alter the call's input.

#### Scenario: Agent receives the outcome reason

- **WHEN** a call is denied
- **THEN** the handler writes `permissionDecisionReason` with the configured refusal message
- **AND** the agent receives that message as the refusal reason

#### Scenario: Diagnostics do not use stderr as the agent channel

- **WHEN** the handler or dispatcher emits diagnostics
- **THEN** those diagnostics go to stderr for human/developer inspection only
- **AND** the agent-facing message is delivered via `permissionDecisionReason` in the stdout protocol JSON

#### Scenario: System does not rewrite the call

- **WHEN** the system intercepts a call
- **THEN** the system only denies or passes the call
- **AND** the system does not modify the call's input

### Requirement: Safe failure

The system MUST fail closed: on a handler error, a handler timeout, a failure
to read the policy, or a malformed policy the action MUST be denied, not
executed. This is guaranteed at two layers: (1) on an error the handler can
detect, the handler itself emits a `deny` with a safe diagnostic message and
exits `2`; (2) if the handler crashes, times out, or emits malformed output, the
dispatcher returns a non-zero status and ZCode's `onError: "deny"` denies the
operation. When the handler detects the error, the agent MUST receive a safe
diagnostic message via `permissionDecisionReason`. The system MUST NOT store
secrets. The contents of intercepted calls MUST NOT be written to Git, logs, or
command-line arguments by default.

#### Scenario: Handler error denies the call

- **WHEN** the interception handler fails or times out
- **THEN** the call is denied (fail closed)
- **AND** the call does not execute

#### Scenario: Malformed policy denies the call

- **WHEN** the handler cannot read or parse the `dangerous_actions` policy
- **THEN** the call is denied (fail closed)
- **AND** the agent receives a safe diagnostic message via `permissionDecisionReason`

#### Scenario: Unrecoverable handler failure still blocks

- **WHEN** the handler crashes or times out and cannot emit a diagnostic
- **THEN** the dispatcher returns a non-zero status and ZCode denies the operation
- **AND** the call does not execute

### Requirement: ReDoS and overload protection

The system MUST protect the interception handler from regular-expression
denial-of-service (ReDoS) and from excessive load when matching a tool call
against the policy patterns. The handler MUST bound the matching input and the
matching time, and MUST fail closed on any bound violation. Specifically:

- **Input size bound.** Before evaluating any pattern, the handler MUST compute
  the length of the canonical JSON match target (`{ tool_name, tool_input }`).
  If it exceeds a fixed limit of **1 MiB (1048576 bytes)**, the handler MUST
  deny the call immediately, without evaluating any pattern.
- **Matching time budget.** The handler MUST enforce a fixed total matching
  budget of **1000 ms** (wall clock, measured across the matching phase and
  checked between patterns). If the cumulative matching time exceeds the
  budget, the handler MUST stop matching and deny the call.
- **Dispatcher process timeout (backstop).** The hook's `timeout_ms` MUST be
  set to **5000 ms**. The dispatcher MUST enforce this timeout and terminate
  the handler's entire process tree, then return a non-zero status; ZCode's
  `onError: "deny"` MUST then deny the operation. This backstop MUST guarantee
  that a single pattern that hangs inside the regex engine cannot block the
  hook beyond the configured timeout.

Exceeding any bound — the size limit, the matching budget, or the dispatcher
timeout — MUST result in a `deny`, never an `allow`. The handler MUST NOT emit
`allow` on a bound violation, and the dispatcher MUST NOT propagate an `allow`
on a timeout. The bounds MUST be fixed handler constants (not user-configurable)
so that the policy format is unchanged.

#### Scenario: Oversized input is denied

- **WHEN** the canonical JSON of `{ tool_name, tool_input }` exceeds 1 MiB
- **THEN** the handler denies the call before evaluating any pattern
- **AND** the call does not execute

#### Scenario: Matching exceeds the time budget

- **WHEN** the cumulative matching time exceeds the 1000 ms budget
- **THEN** the handler stops matching and denies the call
- **AND** the call does not execute

#### Scenario: A single hung regex cannot block the hook

- **WHEN** a single pattern hangs inside the regex engine and never returns
- **THEN** the dispatcher's 5000 ms timeout terminates the handler's process tree
- **AND** the dispatcher returns a non-zero status and ZCode denies the operation
- **AND** the call does not execute

### Requirement: Project root resolution

The handler MUST locate the project root reliably and MUST NOT assume that the
current working directory is the project root. Starting from the current working
directory, the handler MUST walk up the directory tree (bounded, stopping at the
filesystem root) and take the first directory that contains
`.manifest/manifest.yaml` as the project root. The handler MUST read the policy
from `<root>/.manifest/manifest.yaml`. If no ancestor directory contains
`.manifest/manifest.yaml`, the handler MUST fail closed (deny with a safe
diagnostic).

#### Scenario: Root found in an ancestor

- **WHEN** the handler is invoked from a subdirectory of the project
- **THEN** it walks up to the directory containing `.manifest/manifest.yaml`
- **AND** reads the policy from that directory

#### Scenario: No project root found

- **WHEN** no ancestor directory contains `.manifest/manifest.yaml`
- **THEN** the handler fails closed and denies the call with a safe diagnostic

### Requirement: Policy protection and integrity

The policy MUST be protected from modification by an agent and its integrity
MUST be enforced by the Manifest checksum. The policy lives in
`.manifest/manifest.yaml`, which MUST be protected by the existing
`manifest_config_write_guard` hook (it denies writes to `manifest.yaml` and
`manifest.yaml.checksum`). The Manifest checksum
(`.manifest/manifest.yaml.checksum`) MUST be verified before the policy is
acted on, so a tampered policy is rejected rather than silently applied. The
handler MUST read the policy but MUST NOT write it.

#### Scenario: Agent cannot edit the policy

- **WHEN** an agent attempts to write `.manifest/manifest.yaml` or its checksum
- **THEN** the write guard denies the write
- **AND** the policy is unchanged

#### Scenario: Tampered policy is rejected

- **WHEN** the policy file does not match its checksum
- **THEN** validation/synchronization rejects the configuration
- **AND** the tampered policy is not applied

### Requirement: Disabled group and dependencies

The protection MUST be governed by the existing group/hook/dependency model.
The single user-facing switch MUST be the group switch `dangerous_actions.enabled`;
the hook's own `enabled` MUST be a fixed internal `true` (not a second user
switch). When the group is disabled, or when any dependency of the hook is
ineffective, the hook MUST NOT be registered and the handler MUST NOT run. The
group MUST be disabled by default and enabled only by explicit user migration.

#### Scenario: Group disabled

- **WHEN** the `dangerous_actions` group is disabled
- **THEN** the hook is not registered as an active ZCode hook
- **AND** the handler does not run

#### Scenario: Group enabled by explicit migration

- **WHEN** the user explicitly enables the `dangerous_actions` group
- **THEN** the hook becomes effective and the dispatcher invokes the handler on `PreToolUse`