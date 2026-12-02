---
name: manifest-init
description: Connect Manifest to a Git project and manage its linked Todoing/OpenSpec task workflow after connection. Adds only missing files and never overwrites user data.
---

# Manifest Init

Use when the user asks to connect, initialize, install, or repair Manifest, or to prepare, execute, review, complete, or cancel project work in a connected project.

## Contract

- New projects default to both `components.todoing.enabled: true` and `components.openspec.enabled: true`. The switches remain independent and may be explicitly selected during first initialization.
- Ordinary project changes require both Todoing and OpenSpec. If either is disabled, missing, or incompatible, stop before changing project files. Never fall back to Todoing-only or OpenSpec-only task management.
- Existing projects are inspected first. Existing valid files, settings, OpenSpec configuration and Todoing data are preserved byte-for-byte; only missing independent artifacts may be added.
- Never archive, replace, merge, or delete a conflicting user file automatically.
- Never rewrite an existing `.manifest/settings.yaml` or checksum outside the explicit installer migration. The installer migrates a valid legacy `.manifest/manifest.yaml` pair only when the new paths are absent; ambiguous or damaged layouts are a hard stop.
- Verify checksum and schema before any write. Stop on mismatch, missing checksum, malformed switches or unsupported format. Legacy filename migration is checksum-verified, byte-preserving and removes the old pair only after the new pair is verified.
- Hook synchronization: when the configuration has a `hooks:` section, init/update synchronizes the effective hook set into `.zcode/config.json` (object-valued `hooks.events`, dispatcher command plus stable hook-ID argument, no custom ZCode metadata fields). It also deploys the dispatcher, its handler root, and the catalog into the project's `.zcode/hooks/` and references the dispatcher through `${ZCODE_PROJECT_DIR}` (a genuinely resolvable, non machine-dependent path; no bare PATH command). A configuration without a `hooks:` section is left untouched; enabling hooks requires an explicit migration.
- `--sync-hooks` runs only hook synchronization against an existing configuration; it never creates or rewrites Manifest configuration.
- Hook synchronization is idempotent and fail-closed: on abort it writes nothing to ZCode configuration. No daemon or background process is started; ZCode reads hook configuration at session start, so changes apply on a new session (or `/reload` where the client supports it), and new or modified hooks require Trust approval.
- Each context file has an independent `context_files.<id>.enabled` switch. All context-file switches default to false; disabling a switch never deletes an existing file.
- Supported context IDs: `agents` (AGENTS.md), `llm-navigation` (llms.txt), `versioning` (VERSIONING.md), `releases` (RELEASES.md), `logging` (LOG_RULES.md), `code-rules` (CODE_RULES.md), `test-rules` (TEST_RULES.md), `commit-rules` (COMMIT_RULES.md), `version` (VERSION), `llmignore` (.llmignore).
- Seven optional controls default to false: workflow preflight, Git hooks/checks, OpenSpec validation, automated test execution, additional review gate, and additional gates.
- For code changes, the Tester always prepares tests from the OpenSpec spec before implementation; `checks.tests.enabled` controls only whether automated test commands are run.
- Mandatory integrity and installer safety checks are never switchable.
- `temp/` must be excluded from Git; add the rule only if absent.
- Todoing's binary is user-managed. Never download or update it, and never initialize over an existing store or legacy data.
- Todoing is the source of task status, outcome, versions, history, dependencies, Reviews and locks. OpenSpec is the source of requirements, scenarios, design and FR decomposition. Git is the source of code and commits.
- One global Todoing task maps to exactly one OpenSpec change. The Todoing task title equals the OpenSpec change directory ID; Todoing stores the project-scoped `openspec.change` reference. FR items in `tasks.md` are not separate Todoing tasks.
- The Main Orchestrator is the only Todoing API client and lock-token custodian. Role agents never receive the token or call Todoing.
- Only the user approves `backlog → ready`. The Orchestrator records the approved task version as baseline after that decision.
- Do not claim that `actor_id`, prompts, or instructions technically prevent direct CLI/API access by role agents. Until runtime enforcement is implemented and verified, describe the boundary as procedural.
- This skill does not define a task-concurrency limit or account-identity policy. Do not infer or hardcode one.

## Select the mode

Choose exactly one procedure:
- For a connection, initialization, installation, or repair request, use the Connection procedure.
- For project work in an already connected project, use Integrated Todoing/OpenSpec task management.
- Do not run the installer as part of ordinary task management.

## Connection procedure

1. Inspect Git status and project structure. Identify existing Manifest files, OpenSpec state, Todoing binary/config/database/legacy tasks, hooks and local conventions.
2. Run `scripts/install.sh --project <path>`. For a new project, both components default to enabled; explicit first-time overrides use `--todoing enabled|disabled` and `--openspec enabled|disabled`. Select individual context files with repeated `--context-file ID=enabled|disabled`. Existing configurations reject installer overrides. For a new connection, confirm project name, purpose and tracks before writing. Existing valid project metadata is not re-interviewed.
3. Review installed, preserved and pending report sections. Existing destinations are never overwritten.
4. If Todoing is enabled, follow `references/todoing-bootstrap.md`. The binary must already be installed by the user and compatible with the required Manifest API. If it is unavailable or incompatible, report the prerequisite; do not silently disable Todoing.
5. If OpenSpec is enabled, verify `openspec --version` and the generated `openspec/config.yaml`. The installer creates `openspec/specs/` and `openspec/changes/`, and adds the approved config template only when missing. Existing OpenSpec files and configuration are preserved byte-for-byte; missing required directories and a missing config template are added. If a config path is invalid or a conflicting non-file path exists, stop and report the conflict. The OpenSpec CLI must already be installed; never install or update it automatically.
6. If either component is disabled, the connection may be reported, but ordinary project changes must stop until both components are enabled through an explicit configuration change.
7. Validate the resulting connection. File copying alone is not proof of runtime integration.
8. Report installed, preserved, pending and conflicting items separately.

## Integrated Todoing/OpenSpec task management

Use this mode when the project is already connected and the user asks to prepare, start, update, review, complete, or cancel project work.

1. Do not rerun the installer for ordinary task work.
2. Verify `.manifest/settings.yaml` and its checksum. Require both `components.todoing.enabled: true` and `components.openspec.enabled: true`; otherwise stop without modifying project files.
3. Verify Project ID, existing Todoing config/store, compatible Todoing binary and OpenSpec CLI. If bootstrap is incomplete, follow `references/todoing-bootstrap.md` only when the user explicitly asks to initialize Todoing.
4. Read and follow `references/todoing-agent-workflow.md` for every task lifecycle operation.
5. Do not copy the packaged workflow reference into project context files or enable any context-file switches. It is an agent skill reference, not a project template.

## Package

- Installer: scripts/install.sh
- Hook runtime: scripts/manifest-hook-dispatch.pl, scripts/hook-dispatch/, scripts/hook-catalog.json, scripts/hook-sync.pl, scripts/hook-validate.pl, scripts/hook-migrate.pl
- Orchestrator capability issuer: scripts/capability.pl (issue/renew/revoke/status/ensure-key for the Task Write Gate; the Main Orchestrator is the only operator; never receives or stores the Todoing lock token)
- Templates: templates/
- Todoing bootstrap contract: references/todoing-bootstrap.md
- Integrated runtime workflow: references/todoing-agent-workflow.md
- Tests: tests/
