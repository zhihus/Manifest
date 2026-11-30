# Spec Delta

## Purpose

Define the policy for protecting a connected project from dangerous actions
that an AI agent performs through its tools, and the interception mechanism
that decides `allow` / `deny` for each tool call before execution and delivers
the outcome to the agent.

## ADDED Requirements

### Requirement: Dangerous-actions policy

The system MUST define a dangerous-actions policy stored in the Manifest
configuration (`.manifest/settings.yaml`) under the `dangerous_actions` hook
group's `policy`. The policy MUST contain one or more categories, each with one
or more pattern rules matched against the tool-call input (`tool_input`), and a
single refusal message. The policy MUST be user-configurable and MUST take
priority over agent instructions: a policy decision MUST NOT be overridden by a
prompt or by an agent instruction.

#### Scenario: Policy category matches a tool call

- **WHEN** a tool call's input matches a policy category pattern
- **THEN** the system denies the call
- **AND** the decision is independent of the agent's stated intent

#### Scenario: Policy is not overridden by a prompt

- **WHEN** a tool call matches a policy category and the agent's prompt requests the action
- **THEN** the system still denies the call
- **AND** the agent receives the configured refusal message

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
(`.manifest/settings.yaml`) so it can be edited without modifying the handler.
The default message MUST tell the agent that dangerous commands are prohibited
and that, instead of deleting something in the project folder, it must move it
to the `temp/` folder.

#### Scenario: Message is editable without touching the handler

- **WHEN** the user edits the refusal message in `.manifest/settings.yaml`
- **THEN** the next denied call delivers the edited message
- **AND** the handler code is unchanged

### Requirement: Policy validation

The system MUST validate the `dangerous_actions` policy as part of the Manifest
settings validation, before any file is written. It MUST check the policy
structure, required fields, categories, patterns, and the message. Invalid
values MUST fail with the exact path and reason and MUST NOT be coerced.

#### Scenario: Valid policy is accepted

- **WHEN** the `dangerous_actions` policy has a valid structure, non-empty
  patterns, and a non-empty message
- **THEN** the settings validation passes

#### Scenario: Invalid policy is rejected

- **WHEN** the `dangerous_actions` policy has a missing field, an empty pattern,
  or an empty message
- **THEN** the settings validation fails with the exact path and reason
- **AND** no file is written

### Requirement: Agent notification

The system MUST deliver the outcome of each decision to the agent. On `deny`
the agent MUST receive the configured refusal message as the refusal reason. The
system MUST NOT rewrite the agent's intent: it can only deny or pass a call; it
MUST NOT alter the call's input.

#### Scenario: Agent receives the outcome reason

- **WHEN** a call is denied
- **THEN** the agent receives the configured refusal message
- **AND** the message is delivered as the refusal reason

#### Scenario: System does not rewrite the call

- **WHEN** the system intercepts a call
- **THEN** the system only denies or passes the call
- **AND** the system does not modify the call's input

### Requirement: Safe failure

The system MUST fail closed: on a handler error, a handler timeout, a failure
to read the policy, or a malformed policy the action MUST be denied, not
executed. On such a failure the agent MUST receive a safe diagnostic message.
The system MUST NOT store secrets. The contents of intercepted calls MUST NOT be
written to Git, logs, or command-line arguments by default.

#### Scenario: Handler error denies the call

- **WHEN** the interception handler fails or times out
- **THEN** the call is denied (fail closed)
- **AND** the call does not execute

#### Scenario: Malformed policy denies the call

- **WHEN** the handler cannot read or parse the `dangerous_actions` policy
- **THEN** the call is denied (fail closed)
- **AND** the agent receives a safe diagnostic message