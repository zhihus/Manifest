# Manifest Hook Configuration Architecture

# Metadata
> **Status: draft**  
> **Type: architecture decision**  
> **Version: 0.1.0**  
> **Updated: 2026-11-30**

## 1. Purpose

This document defines the target configuration, dependency, installation, and execution model for Manifest hooks in ZCode. It records architecture decisions and distinguishes implemented functionality from the parts still being designed.

Manifest remains a `doc` project: rules and configuration are specified here; local installation, synchronization, and validation scripts execute them in connected projects.

**Implementation status:** the project-local dispatcher, catalog, and only catalog-registered production handlers are deployed into `.zcode/hooks/`; synchronization and cross-platform launch are covered by automated tests. The complete group and DAG dependency model in Sections 3–5 remains separate work. The real ZCode 4.0.0 runtime has been checked through the built-in Trust CLI and app-server: Trust, SessionStart, and PreToolUse allow/deny. ZCode 4.0.0 has no `/reload` command; a new session reloads the configuration. The runtime deny scenario must be repeated after the protocol correction.

## 2. Terms and required status

A **hook** is an individual check or action triggered by a ZCode event.

A **group** is a set of related hooks that the user can enable or disable as a whole.

A **dependency** is an activation prerequisite: a dependent hook can be effective only when all prerequisite hooks are effective. This is a configuration dependency, not a guarantee that another event's hook has successfully run in the current session.

A **required hook** is a hook on which at least one other enabled hook depends. Required status is derived from the dependency graph, not stored as a separate flag.

An **optional hook** is a hook on which no other hook depends. It can be disabled independently, provided this does not violate dependencies of other enabled hooks.

Hooks have no independent `required` flag: it would create a second source of truth that could contradict the dependency graph.

## 3. Configuration model

Manifest configuration stores the desired state of groups and hooks:

- `group.enabled` — whether the group is enabled;
- `hook.enabled` — whether an individual hook is enabled;
- `hook.depends_on` — IDs of prerequisite hooks.

Effective state is computed, not stored separately:

`effective(h) = group(h).enabled AND hook(h).enabled AND all(effective(d) for d in dependencies(h))`

A hook runs only when its effective state is true.

Example:

```yaml
hooks:
  groups:
    task_lifecycle:
      enabled: true
      hooks:
        project_context:
          enabled: true
          depends_on: []
        task_exists:
          enabled: true
          depends_on: [project_context]
        write_guard:
          enabled: true
          depends_on: [task_exists]
        stop_validation:
          enabled: false
          depends_on: [task_exists]
```

In this example, `project_context` and `task_exists` are required by enabled dependents. `write_guard` and `stop_validation` are optional leaf hooks. The disabled `stop_validation` does not affect the others.

## 4. Dependency and toggle rules

1. When a group is disabled, none of its hooks run, regardless of individual flags.
2. When a group is enabled, only hooks with `enabled: true` and satisfied dependencies run.
3. When a prerequisite hook is disabled, the validator finds all enabled dependents recursively across the graph.
4. The user is offered a cascade-disable action or cancellation. Settings change only after confirmation; silent disabling is prohibited.
5. Cascading disable sets dependent hooks' `enabled` values to false. Re-enabling the prerequisite does not automatically re-enable them.
6. Disabling a group disables it as a whole but preserves individual hook flags. Re-enabling the group restores its previously configured composition.
7. Dependencies may cross group boundaries. Disabling a prerequisite group makes dependent hooks in other groups ineffective; the validator reports this and offers to disable the dependent hooks or leave their settings unchanged. Dependents do not run while the prerequisite is disabled.
8. Cycles, unknown IDs, and dependencies on hooks in missing groups are configuration errors; installation must fail.
9. The dependency graph must be acyclic (a DAG). Topological sorting is used to validate and evaluate effective state; it does not define ZCode execution order across different events.
10. “Required” means only that dependent hooks exist. It does not mean the hook cannot be disabled together with all its descendants or with its group.

## 5. Proposed groups

This initial catalog is a proposal. The final composition and exact dependencies must be approved before implementation.

| Group | Purpose | Example hooks |
|---|---|---|
| `session` | Identify project and session | `project_context` |
| `task_lifecycle` | Bind work to a task | `task_exists`, `task_status_check` |
| `openspec` | Validate change and its tasks | `change_exists`, `change_tasks_check` |
| `write_guard` | Control file modifications | `task_write_gate`, `scope_write_gate` |
| `completion` | Validate completion | `openspec_completion_check`, `todoing_completion_check` |
| `git` | Control Git operations | `commit_task_link_check`, `pre_commit_validation` |

Groups are configuration conveniences, not dependency-graph boundaries. Dependencies are declared between individual hooks. Shared prerequisites can live in a base group and be dependencies of multiple groups.

## 6. ZCode execution points

Use only events required by a specific check:

| ZCode event | Responsibility |
|---|---|
| `SessionStart` | Identify project and validate configuration availability; do not duplicate instructions from AGENTS.md |
| `PreToolUse` | Block prohibited operations before the tool executes |
| `PostToolUse` | Record an action result or update verified state when needed |
| `PostToolUseFailure` | Diagnose hook/tool failure and provide safe recovery |
| `Stop` | Validate completion conditions and return a specific reason for unfinished work |

Do not create a hook merely to use an event. Every catalog entry must define its purpose, inputs, condition, allow/deny result, and test scenario.

Blocking `PreToolUse` hooks must fail closed: an error, timeout, or malformed script response must not allow a prohibited operation. Diagnostic hooks may fail open only when explicitly documented.

`Stop` is not an absolute barrier: ZCode limits consecutive continuations. Therefore, mandatory write prohibitions must primarily be enforced through `PreToolUse`, not only through a final check.

## 7. Execution architecture

Components:

1. **Manifest config** — source of truth for groups, individual flags, and dependencies.
2. **Hook installer/synchronizer** — a local script that reads Manifest configuration, validates the graph, and synchronizes the effective hook set with ZCode configuration.
3. **Hook scripts** — small, separate check scripts. They do not keep duplicate settings and receive event context through ZCode JSON stdin.
4. **ZCode Hooks** — invokes installed scripts on events.

**Placement and launch.** During project init/update the synchronizer deploys
the dispatcher, its approved handler root (`hook-dispatch/`), and the catalog
(`hook-catalog.json`) into the project's `.zcode/hooks/` directory. Each
project becomes self-contained for hooks: the dispatcher locates itself
(`__FILE__`) and finds its sibling `hook-dispatch/` and `hook-catalog.json`
without any `PATH` lookup. The generated entry references the dispatcher through
the ZCode template variable `${ZCODE_PROJECT_DIR}` (for example,
`${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch`), which ZCode expands
at hook-run time. This is a genuinely resolvable, non machine-dependent path:
no bare `PATH` command and no hardcoded absolute path. The entry points are
cross-platform: on Unix the Perl dispatcher itself with a shebang and the
executable bit; on Windows a `.cmd` wrapper that invokes the Perl dispatcher.

No persistent background process is required. Synchronization runs during project init/update and on explicit request; configuration changes take effect in a new ZCode session or after a supported reload command.

The installer must:
- preserve hooks not managed by Manifest;
- modify/delete only entries managed by Manifest. Ownership is determined solely by the supported process-runner data: the dispatcher command basename (`manifest-hook-dispatch`, regardless of path and `.pl`/`.cmd` extension) plus the dedicated stable hook-ID argument (`<group>/<hook>`). No custom metadata fields are added to the ZCode configuration; a partial or ambiguous ownership match is an abort with no write;
- be idempotent;
- verify writes and report conflicts;
- never enable a hook whose dependencies are ineffective;
- not treat successful installation as proof that ZCode actually executes the hook.

## 8. ZCode compatibility and limitations

ZCode supports local process/shell runners, events such as `SessionStart`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, and `Stop`, and per-hook enablement. Hook configuration is captured at session start. `PreToolUse` supports an explicit deny decision; hook failure behavior is configurable through `onError`.

Current ZCode documentation confirms workspace hooks in `.zcode/config.json` and `zcode.json`; new or modified workspace hooks require manual Trust and do not run before approval. A session reads hook configuration at startup; changes apply after a new session or a reload command when the client version provides one. ZCode 4.0.0 does not expose `/reload`, so open a new session to apply hook changes. This is a version-specific client limitation, not a blocker for hook execution. If the target version does not support workspace hooks, use plugin hooks as a separate adapter without changing Manifest's configuration model.

ZCode contract source: https://zcode.z.ai/en/docs/hooks  
Compatibility must be tested against the actually installed ZCode version before implementation is approved.

## 9. Errors and diagnostics

The installer/validator must report:
- unknown hook ID or dependency;
- dependency cycle, including the chain;
- enabled hook with a disabled dependency;
- disabled group on which hooks in other groups depend;
- ZCode config synchronization conflict;
- unavailable runner/script or incompatible ZCode version.

Every failure must include the hook ID, exact reason, and corrective action. Silently skipping a required check is prohibited.

## 10. Scope and implementation stages

This document defines the model, but does not approve a complete final hook catalog or immediate installation in projects.

To consider the target model fully implemented, the remaining work is:
1. inventory real Manifest workflows and available ZCode events;
2. approve the complete hook catalog, including inputs, outcomes, and tests;
3. implement and validate DAG dependencies and effective-state evaluation;
4. approve default values;
5. complete workspace-hook verification in the installed ZCode version, including Trust and execution in a live session;
6. confirm validator, synchronizer, and policy behavior through automated tests and runtime verification.

Architecture acceptance criteria:
- every hook has a unique ID and purpose;
- required status is derived unambiguously from dependencies;
- disabling any element cannot leave enabled dependents with unsatisfied prerequisites;
- group disablement is predictable and reversible;
- installation does not affect foreign hooks;
- failures of blocking checks do not permit prohibited operations;
- behavior is confirmed by automated tests and verification in ZCode.

## 11. Implemented Task Write Gate (first version)

The Task Write Gate is a practical mechanism for controlling an agent's standard
operations, not an OS security boundary. It restricts `Write`/`Edit` and `Bash`,
but it does **not** protect against a process that deliberately bypasses OS
restrictions with the same rights. Deferred security hardening is listed in
`design.md` (section "Future security hardening").

### 11.1 Composition

- handler `write_guard/task_write_gate` (`hook-dispatch/task_write_gate.pl`) —
  blocking `PreToolUse` (`onError: deny`);
- shared library `hook-dispatch/task_write_gate_lib.pl` (deployed alongside the
  handlers by the synchronizer);
- Orchestrator tool `scripts/capability.pl`
  (`issue` / `renew` / `revoke` / `status` / `ensure-key`).

### 11.2 Policy

- `Write` / `Edit` / `ApplyPatch` are permitted only with a valid capability
  bound to the project, the session and the task;
- protected control state (`.manifest/settings.yaml`, `.manifest/manifest.yaml`
  and their control files, `.zcode/config.json`, `.zcode/hooks/**`,
  `.zcode/task-write-gate/**`) is denied even with a valid capability;
- `Bash` is denied while an authorization is active; outside an active
  authorization, ordinary `Bash` work is unaffected;
- writes are confined to the authorized project root: absolute and relative
  paths are normalized (collapse of `.`/`..` and duplicate separators, `/` vs `\`
  separators), and any path leading outside the project — via `..`, a relative
  escape or a sibling prefix — is denied;
- the project root is verified separately: every existing component from the
  filesystem root down to the root (inclusive) must be a plain directory, not a
  symlink/reparse point; confirmed detection in the current Windows/MSYS
  environment covers regular symlinks (file and directory) and junctions (via
  `mklink /J`), all detected through `perl -l`; other reparse point types (volume
  mount points, object-ID links, etc.) are not verified and must not be treated
  as supported; an unverifiable or unsafe root denies writes (fail closed), the
  same as a capability mismatch;
- the target path is verified component by component (existing parent
  directories and the final file): a symlink/reparse point (confirmed types —
  regular symlinks and junctions) leading outside the project or to a protected
  file denies the write; if a component cannot be verified reliably, the decision
  is a denial (fail closed);
- unconfirmed tools (`Agent`/`Task`, `mcp__*`) are denied while an authorization
  is active;
- read-only tools are never blocked;
- any mismatch, error, expiry, corruption or missing state fails closed.

### 11.3 Storage and trust

Project storage (the `.zcode/` directory is excluded from Git):

- `.zcode/task-write-gate/key` — local HMAC key (permissions 0600);
- `.zcode/task-write-gate/caps/<session>.json` — capability document;
- `.zcode/task-write-gate/lock-state/<session>.json` — non-secret lock-state
  sidecar (v1): fencing generation, task, lock owner, expected
  `lock_expires_at` and `lock_confirmed_at`. The sidecar contains no Todoing
  token.

The trust model is **cooperative**: the signature (HMAC) provides tamper-evidence
within the workflow, but does not isolate the key or the issuance operation from
processes with the same OS rights. The Todoing `lock_token` remains exclusively
with the Orchestrator and is not passed to `capability.pl`, the handler, the
sidecar, capability files, logs or child-process arguments.

### 11.4 Capability lifecycle

- **Issue (`issue`)** — only after lock confirmation (lock acquired): the
  capability is written atomically together with the lock-state sidecar; TTL
  never exceeds the remaining lock lifetime. If a previous capability exists,
  it is revoked before the new one is written (`previous_capability_revoked`).
- **Renew (`renew`)** — only after a successful heartbeat: requires
  `--heartbeat-ok-at` (not in the future, not later than `lock_expires_at`,
  newer than the existing capability); the fencing generation and
  `lock_expires_at` must match the sidecar and the existing capability; the
  task and owner are inherited from the existing capability (an explicit
  mismatch is an abort); TTL never exceeds the remaining lock lifetime.
- **Revoke (`revoke`)** — on lock loss, heartbeat error, task completion or
  cancellation, or session end: `--reason lock-loss|heartbeat-error|
  task-terminal|task-cancelled|session-end` (default `unspecified`). Both the
  capability and the sidecar are removed.
- **Fencing-generation change** — the old capability must not remain valid:
  issuing the new capability revokes the previous capability and its sidecar;
  even if the old capability is restored manually, the handler rejects it as
  inconsistent with the sidecar (fail closed).
- The handler never receives the `lock_token`: it confirms the lock state
  through the capability and the validated sidecar (matching project/session,
  compatible fencing generation, task, owner, `lock_expires_at`,
  `lock_confirmed_at`). Any mismatch, corruption or inability to confirm is a
  denial.

### 11.5 Boundaries of the first version

Without an active authorization, `Write`/`Edit` is denied while `Bash` is
allowed: an intentional boundary of the first version (see `design.md`).
Protection against deliberate OS circumvention, a distinct principal for the
signing broker, and complete subagent/MCP coverage are deferred to the security
hardening stage and are not implemented in this version.
