# Integrated Todoing/OpenSpec Agent Workflow

This reference defines the runtime workflow for ordinary project changes in a
Manifest-connected project. Todoing and OpenSpec are both required. A Todoing-only
or OpenSpec-only fallback is not supported.

## Preconditions

1. Read `.manifest/manifest.yaml` and its checksum sidecar. Stop if checksum,
   schema, or configuration is invalid.
2. Require both `components.todoing.enabled: true` and
   `components.openspec.enabled: true`. If either is false or missing, stop
   before modifying project files; do not fall back to a single-component mode.
3. Require the existing `.manifest/project-id`, Todoing config/store, a
   compatible Todoing binary, and a working OpenSpec CLI/project configuration.
   If Todoing bootstrap is incomplete, follow `todoing-bootstrap.md` only when
   the user explicitly asks to initialize Todoing.
4. Require Todoing version `1.2.0` and a build from source commit
   `6acca6087fbd4b39ad0dcd5f12db52dc4d84b163` or a verified descendant.
   Public Todoing `main` does not provide the external-reference, Review, and
   final-commit operations required by this workflow. Verify build provenance
   separately because `todoing version` may not report its source commit.
5. The Main Orchestrator is the only Todoing API client and lock-token custodian.
   Role agents do not receive the token and do not call Todoing.

## Sources of truth

- Todoing: task status/outcome, versions, operation history, dependencies,
  Review history, locks and final commit marker.
- OpenSpec: requirements, scenarios, design when needed, FR decomposition,
  checks and completion records.
- Git: source code, branches and commits.
- Manifest: orchestration policy, role permissions and cross-system consistency.

One global Todoing task maps to exactly one OpenSpec change. The Todoing task
title MUST equal the OpenSpec change directory ID. Store one project-scoped
external reference through namespace `openspec.change`, relation `implements`,
and value equal to that directory ID. FR items in `tasks.md` are not separate
Todoing tasks.

## API transport

Use only the public Todoing JSON API. Each call is a separate process:

```bash
printf '%s' '{"api_version":1,"project_id":"<PROJECT_ID>","actor_id":"manifest-orchestrator","operation":"task.list","args":{}}' | todoing --json api
```

- Send exactly one JSON request on stdin and read exactly one JSON response on stdout.
- Handle errors by machine-readable `error.code`, not message text.
- The envelope requires `api_version: 1`, `project_id`, `actor_id`,
  `operation`, and `args`.
- Never pass `lock_token` in CLI arguments, task content, labels, prompts,
  logs, or Git.
- Do not read or modify the SQLite database directly.

## Backlog: task and change preparation

Analyst works with the user. Task creation is part of collaborative Backlog
preparation; it is not permission to implement.

1. At the start, call `task.list` and inspect relevant active tasks. Reuse an
   existing task with the same intended outcome. If a possible match is hidden
   by another owner's lock or cannot be verified, stop and resolve uncertainty;
   do not assume the task is absent.
2. Create exactly one Todoing task for the independently meaningful user
   outcome, in `backlog`. The title is the stable OpenSpec change directory ID.
   The body MUST follow the five-section template in
   `todoing-task-template.ru.md` (authoritative RU; `.en.md` is its translation).
   Do not create Todoing tasks for FR items, implementation steps or temporary checks.
   Creating the task does not authorize execution; only the user approves
   `backlog → ready`.
3. Create exactly one OpenSpec change under `openspec/changes/<change-id>/`,
   using the same ID as the Todoing task title. Prepare `proposal.md`,
   `spec.md`, optional `design.md`, and `tasks.md` according to
   `openspec-rules.md`. Every requirement has scenarios; every FR task maps
   to scenarios and has a mechanical stop criterion.
4. Add the project-scoped Todoing external reference with
   `task.external-ref.add`: namespace `openspec.change`, value
   `<change-id>`, relation `implements`, scope `project`.
5. Discuss and refine the task and OpenSpec artifacts with the user. Check for
   duplicates and real dependencies before approval. Do not acquire a lock,
   dispatch implementation, or change the task to `ready` during preparation.

## User approval and baseline

Only the user may approve execution by deciding to move the task from
`backlog` to `ready`. An explicit decision to execute the prepared task is
required; a request to discuss, analyze, or prepare a plan is not approval.

After the user approves:
1. The Orchestrator performs the user-authorized `backlog → ready` transition
   through `task.status.set`.
2. Read the resulting current task version with `task.get`.
3. Record that exact version as the approved baseline with
   `task.version.approve`.
4. A material scope or acceptance-criteria change after approval requires a
   new explicit user decision and a new approved baseline.

## Dependencies

- Add/remove real prerequisite relationships with `task.dependency.add` and
  `task.dependency.remove`.
- Inspect them with `task.dependency.list` before dispatch.
- Every prerequisite must have outcome `completed`.
- If a prerequisite is incomplete, locked, or cannot be verified, do not start.

## TEST FIRST

For every code change, the Tester prepares tests from the OpenSpec scenarios and
properties before the Implementer starts. The Tester works from the spec, not
from implementation code. The Implementer does not write or modify those tests.
The `checks.tests.enabled` switch controls only automated test execution; when
false, test commands are recorded as `SKIPPED`, not `PASSED`. It does not
disable the Tester or permit implementation to begin without prepared tests.
For documentation-only changes, mark the task `doc-only` and omit the test-writing
step; independent Documentation Review remains mandatory.

## Execution and lock custody

1. Acquire the task lock with `task.lock.acquire`.
2. Immediately move `ready → in_progress` with `task.status.set`, supplying
   the token in the request envelope.
3. Keep `owner_id`, `lock_token`, `fencing_generation`, and expiry in
   protected Main Orchestrator session state.
4. Send `task.lock.heartbeat` immediately before each blocking role-agent run.
   Do not heartbeat while the role agent is running.
5. Never give the token to a role agent. Every owner operation includes the
   token in the envelope and current owner ID/generation in its arguments.
6. On `stale_lock`, stop using the old token.
7. Execute OpenSpec waves sequentially. One subagent run handles one FR task;
   do not dispatch a whole wave or multiple roles in parallel. Follow the
   project's approved concurrency policy; this skill does not set a limit.

## Review and completion

1. After implementation, attach meaningful commits with `task.commit.add`.
2. Before independent review, move the task to `review`.
3. Record Review with `task.review.add`, linked to the exact reviewed
   `version_no`. Use a stable `review_id`, reviewer identity, outcome,
   and ordered comments.
4. The executor never reviews its own work.
5. On `approved`, move the task to `verified`.
6. On `changes_requested`, Todoing increments `revision_count` atomically
   once per new Review record; return the task to `in_progress`.
7. After acceptance checks, archive the OpenSpec change with
   `openspec archive <change-id> --yes`, merge the Git branch according to
   project rules, record the final merge SHA through
   `task.commit.finalize`, move the task to `completed`, then release the lock.
8. `verified` is not `completed`. Only the Orchestrator performs final
   acceptance and completion.

## Cancellation and recovery

- Any agent may recommend cancellation with a reason; only the user may approve.
- After user approval, call `task.cancel` with the reason, archive the change
  using `openspec archive <change-id> --yes --skip-specs`, and release the lock.
  Do not merge cancelled delta specs into permanent specifications.
- After interruption, reconcile Todoing, OpenSpec and Git before retrying:
  `task.get`, `task.version.list`, `task.history.list`,
  `task.review.list`, `task.dependency.list`, external references,
  OpenSpec change/archive state, and Git branch/commit state.
- Never blindly repeat a non-idempotent operation.
- On `lock_expired`, wait for the lease plus recovery grace, then call
  `task.lock.recover`; use only the new token and fencing generation.
- On a lost release response, confirm ownership with
  `task.lock.heartbeat` before retrying release.
- Todoing, OpenSpec and Git do not share a transaction. Stop and escalate if
  their state is ambiguous.

## Trust boundary

`actor_id` is attribution, not authentication. Main-Orchestrator-only API usage
and lock-token custody are workflow rules unless the execution environment
restricts direct CLI/API access for role agents. Do not claim that prompts or
instructions alone prevent bypass. If role agents have unrestricted CLI
access, report that strict role isolation is not technically enforced.
