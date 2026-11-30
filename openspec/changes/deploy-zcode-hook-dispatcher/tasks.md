# Tasks

## 1. Skill package completeness

- [ ] FR 1.1 Complete the skill package so every hook script is installed together with the skill. The skill directory MUST contain the dispatcher, `hook-dispatch/`, `hook-catalog.json`, `hook-sync.pl`, `hook-validate.pl`, and `hook-migrate.pl`; SKILL.md's Package section MUST list them. Stop when the skill directory contains all hook scripts and SKILL.md's Package section lists each of them.
  Maps to scenarios: Skill package contains all hook scripts

## 2. Deployment implementation

- [ ] FR 2.1 Deploy the dispatcher, `hook-dispatch/`, and `hook-catalog.json` into the project's `.zcode/hooks/` directory during install or sync. The deployment MUST be idempotent (re-running leaves the deployed files unchanged when nothing else changed) and MUST copy from the skill's script directory (located via `__FILE__`) so the deployed dispatcher resolves its handler root and catalog from the project-local location. Stop when a synced project has the dispatcher, handler root, and catalog under `.zcode/hooks/` and re-sync leaves them unchanged.
  Maps to scenarios: Install deploys the dispatcher into the project; Re-sync is idempotent
- [ ] FR 2.2 Create the cross-platform entry points under `.zcode/hooks/`: on Unix, `manifest-hook-dispatch` carrying a `#!/usr/bin/env perl` shebang and the executable bit (a copy of the Perl dispatcher); on Windows, `manifest-hook-dispatch.cmd` containing `@perl "%~dp0manifest-hook-dispatch.pl" %*`. The synchronizer MUST select the entry point matching the host OS. Stop when both entry points exist, the Unix one is executable with a shebang, and the Windows `.cmd` invokes the Perl dispatcher.
  Maps to scenarios: Unix entry point launches the dispatcher; Windows entry point launches the dispatcher
- [ ] FR 2.3 Generate the configuration with a genuinely resolvable launch path: the `command` value MUST be `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch` (Unix) or `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd` (Windows), selected by host OS. The bare PATH command MUST no longer be emitted. Stop when a synced configuration carries the `${ZCODE_PROJECT_DIR}` form for the host OS and no bare `manifest-hook-dispatch` command remains.
  Maps to scenarios: Generated config uses the project template variable
- [ ] FR 2.4 Harden ownership detection so a Manifest-owned entry is recognized by the dispatcher command basename regardless of path and extension (bare, `.pl`, `.cmd`) together with the stable hook-ID argument, on both operating systems. Foreign entries MUST be preserved. Stop when project-local dispatcher entries (Unix and Windows forms) are recognized as owned and updated/deleted, while foreign entries are preserved.
  Maps to scenarios: Project-local dispatcher entry is recognized

## 3. Tests

- [ ] FR 3.1 Add tests for install, update, command resolution, and dispatcher launch on both Windows and Linux. Cover: deployment into `.zcode/hooks/`, idempotent re-sync, the `${ZCODE_PROJECT_DIR}` command form, OS-appropriate entry-point selection, ownership recognition of project-local entries, and dispatcher launch from a project path containing spaces and non-standard characters. Stop when the new tests pass on both operating systems.
  Maps to scenarios: Install deploys the dispatcher into the project; Re-sync is idempotent; Generated config uses the project template variable; Unix entry point launches the dispatcher; Windows entry point launches the dispatcher; Paths with spaces and non-standard characters; Project-local dispatcher entry is recognized

## 4. Verification and acceptance

- [ ] FR 4.1 Run the complete relevant test suite on Windows and Linux; run OpenSpec validation and repository CI checks. Fix all failures and any documentation/code mismatches before marking complete. Stop when all tests pass on both operating systems and OpenSpec validation reports no errors.
  Maps to scenarios: Re-sync is idempotent; Generated config uses the project template variable
- [ ] FR 4.2 Repeat the FR 5.3 runtime verification on an installed ZCode 4.0.0: Trust approval, `/reload`, SessionStart execution, and PreToolUse allow/deny. Record the exact version and observed results. If GUI verification is impossible, explicitly record the blockage. Do NOT mark this task complete without actual runtime confirmation. Stop when the runtime results are recorded (success or an explicit, documented blockage).
  Maps to scenarios: Install deploys the dispatcher into the project; Unix entry point launches the dispatcher; Windows entry point launches the dispatcher

## Acceptance gate

Do not mark this change complete until all tasks above are checked, the deployment and launch tests actually ran successfully on both operating systems, no user-owned ZCode entries are changed, FR 4.2 has a recorded runtime result (or an explicit documented blockage), and the final diff contains no secrets or temporary/local artifacts.