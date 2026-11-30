# Design: Integrated manifest-init workflow

## Decisions

1. Todoing and OpenSpec are both enabled by default for new projects. Their
   configuration switches remain independent; if either is disabled, ordinary
   project changes requiring the integrated workflow stop. The agent must not
   silently fall back to Todoing-only or OpenSpec-only task management.
2. Existing valid `.manifest/manifest.yaml` files and checksums remain
   byte-identical. No automatic migration or default rewrite is introduced.
3. The Main Orchestrator is the sole Todoing API client and lock-token custodian.
   Role agents never receive the token and never call Todoing.
4. Analyst and user prepare the Todoing task in `backlog`. The task title equals
   the OpenSpec change directory ID. One project-scoped
   `openspec.change` external reference links them. One global Todoing task
   maps to one OpenSpec change; FR items in `tasks.md` are not Todoing tasks.
5. The user alone approves `backlog → ready`. At that transition the
   Orchestrator records the approved task version using
   `task.version.approve`. Discussion, analysis, or planning is not approval.
6. OpenSpec contains proposal, requirements/scenarios, optional design, FR
   decomposition, and completion records. The workflow follows root
   `openspec-rules.md`: one FR per executor run, sequential waves, mechanical
   stop criteria, and no parallel role-agent dispatch.
7. Todoing remains the source of task status/history/versions/Reviews/locks;
   OpenSpec is the source of requirements and decomposition; Git is the source
   of code and commits.
8. The task lifecycle is `backlog → ready → in_progress → review → verified
   → completed`. A Reviewer is independent of the executor. Completion is
   performed only by the Orchestrator after OpenSpec archive, Git merge, and
   final commit marker. Cancellation requires user approval, records
   `outcome=cancelled`, and archives the change with `--skip-specs`.
9. The skill must not claim that instructions or `actor_id` technically
   prevent direct Todoing CLI/API access. Hook-based enforcement is a separate
   implementation; until present and verified, describe the limitation
   accurately.
10. The skill does not define a concurrency limit or account-identity policy.
    It must not hardcode a single-active-task limit while that architecture is
    being discussed separately.

## Verification

- Installer regression test asserts both component defaults are true.
- Skill and runbook regression tests assert the integrated workflow and reject
  stale Todoing-only/frozen-stage instructions.
- Existing-config preservation, checksum, context-file defaults, and optional
  check defaults remain covered.
