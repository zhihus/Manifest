# Tasks

## 1. Skill package completeness

- [x] FR 1.1 Complete the skill package so every hook script is installed together with the skill. The skill directory MUST contain the dispatcher, `hook-dispatch/`, `hook-catalog.json`, `hook-sync.pl`, `hook-validate.pl`, and `hook-migrate.pl`; SKILL.md's Package section MUST list them. Stop when the skill directory contains all hook scripts and SKILL.md's Package section lists each of them.
  Maps to scenarios: Skill package contains all hook scripts

## 2. Deployment implementation

- [x] FR 2.1 Deploy the dispatcher, `hook-dispatch/`, and `hook-catalog.json` into the project's `.zcode/hooks/` directory during install or sync. The deployment MUST be idempotent (re-running leaves the deployed files unchanged when nothing else changed) and MUST copy from the skill's script directory (located via `__FILE__`) so the deployed dispatcher resolves its handler root and catalog from the project-local location. Stop when a synced project has the dispatcher, handler root, and catalog under `.zcode/hooks/` and re-sync leaves them unchanged.
  Maps to scenarios: Install deploys the dispatcher into the project; Re-sync is idempotent
- [x] FR 2.2 Create the cross-platform entry points under `.zcode/hooks/`: on Unix, `manifest-hook-dispatch` carrying a `#!/usr/bin/env perl` shebang and the executable bit (a copy of the Perl dispatcher); on Windows, `manifest-hook-dispatch.cmd` invoking the Perl dispatcher. The wrapper MUST resolve Perl robustly rather than relying on a bare `perl` being globally on PATH (Perl is not guaranteed to be resolvable by cmd.exe even when installed, e.g. Git for Windows bundles it under `usr/bin`); it records this machine's resolved interpreter path (a gitignored, machine-local artifact) and falls back to `perl`. The synchronizer MUST select the entry point matching the host OS. Stop when both entry points exist, the Unix one is executable with a shebang, and the Windows `.cmd` launches the Perl dispatcher even when `perl` is not on the launching shell's PATH.
  Maps to scenarios: Unix entry point launches the dispatcher; Windows entry point launches the dispatcher
- [x] FR 2.3 Generate the configuration with a genuinely resolvable launch path: the `command` value MUST be `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch` (Unix) or `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd` (Windows), selected by host OS. The bare PATH command MUST no longer be emitted. Stop when a synced configuration carries the `${ZCODE_PROJECT_DIR}` form for the host OS and no bare `manifest-hook-dispatch` command remains.
  Maps to scenarios: Generated config uses the project template variable
- [x] FR 2.4 Harden ownership detection so a Manifest-owned entry is recognized by the dispatcher command basename regardless of path and extension (bare, `.pl`, `.cmd`) together with the stable hook-ID argument, on both operating systems. Foreign entries MUST be preserved. Stop when project-local dispatcher entries (Unix and Windows forms) are recognized as owned and updated/deleted, while foreign entries are preserved.
  Maps to scenarios: Project-local dispatcher entry is recognized

## 3. Tests

- [x] FR 3.1 Add tests for install, update, command resolution, and dispatcher launch on both Windows and Linux. Cover: deployment into `.zcode/hooks/`, idempotent re-sync, the `${ZCODE_PROJECT_DIR}` command form, OS-appropriate entry-point selection, ownership recognition of project-local entries, and dispatcher launch from a project path containing spaces and non-standard characters. Stop when the new tests pass on both operating systems.
  Maps to scenarios: Install deploys the dispatcher into the project; Re-sync is idempotent; Generated config uses the project template variable; Unix entry point launches the dispatcher; Windows entry point launches the dispatcher; Paths with spaces and non-standard characters; Project-local dispatcher entry is recognized

## 4. Verification and acceptance

- [x] FR 4.1 Run the complete relevant test suite on Windows and Linux; run OpenSpec validation and repository CI checks. Fix all failures and any documentation/code mismatches before marking complete. Stop when all tests pass on both operating systems and OpenSpec validation reports no errors.
  Maps to scenarios: Re-sync is idempotent; Generated config uses the project template variable
- [ ] FR 4.2 Repeat the FR 5.3 runtime verification on an installed ZCode 4.0.0: Trust approval, `/reload`, SessionStart execution, and PreToolUse allow/deny. Record the exact version and observed results. If GUI verification is impossible, explicitly record the blockage. Do NOT mark this task complete without actual runtime confirmation. Stop when the runtime results are recorded (success or an explicit, documented blockage).
  Maps to scenarios: Install deploys the dispatcher into the project; Unix entry point launches the dispatcher; Windows entry point launches the dispatcher

  **BLOCKAGE (recorded 2026-11-30).** Runtime verification was NOT performed and
  this task is intentionally left unchecked. ZCode 4.0.0 is installed at
  `C:\Program Files\ZCode` (version confirmed as `4.0.0` from `app.asar`). The
  FR 5.3 procedure requires the desktop GUI, which this agent cannot drive: the
  Trust review lives in Settings → Hooks, `/reload` is an interactive client
  command, and SessionStart / PreToolUse allow/deny are observed inside a live
  ZCode session. No supported non-interactive interface was found for Trust
  approval or session reload. Per the task's own rule and the requester's
  instruction, FR 5.3 is not marked complete without real runtime confirmation.
  Non-GUI evidence obtained instead (recorded here as partial, not as FR 5.3
  completion): the deployment and launch tests (`test-hook-deploy.sh`) exercise
  the real dispatcher and the real handlers directly on both Windows and Linux
  (SessionStart allow exit 0; PreToolUse safe allow exit 0; PreToolUse protected
  deny exit 2 with the deny JSON), and the generated configuration uses the
  `${ZCODE_PROJECT_DIR}` entry point. What remains unverified is ZCode's own
  Trust/reload gate and its in-session hook invocation, which require the GUI.


## 5. Defects found and fixed during implementation

The following defects surfaced while implementing and testing the deployment; each
was fixed within this change (they are not new scope, but corrections of the
deployment path under test):

- **Dispatcher self-location on Windows.** `manifest-hook-dispatch.pl` stripped the
  file-name component with a forward-slash-only pattern, so a Windows `__FILE__`
  (backslash-separated) yielded an empty script directory and the dispatcher failed
  with `CATALOG_MISSING: /hook-catalog.json` under cmd.exe. Fixed by normalizing
  backslashes to forward slashes before the file-name strip.
- **Ownership extension strip.** The basename normalizer used `\\.` (escaped
  backslash then any char) instead of `\.` (literal dot), so `.pl`/`.cmd` suffixes
  were never stripped and project-local entries were re-appended on every sync
  (duplicate entries, no convergence). Fixed to `\.(?:pl|cmd)\z`.
- **Idempotent write return value.** `write_if_changed` returned a falsey value when
  the destination already matched, and callers treated a falsey return as a
  deployment failure, aborting every re-sync. Fixed so the no-op success returns
  true; only real I/O errors return false.
- **Windows overwrite of a read-only target.** Overwriting an existing read-only
  file (the chmod 0755 entry point) failed on Windows; the writers now remove the
  destination before rewriting.
- **CRLF in deployed Perl artifacts.** A Windows checkout carried CRLF into the
  deployed shebang (`#!/usr/bin/env perl\r`), breaking the Linux launch with
  `perl\r: No such file or directory` (rc 127). Deployment now normalizes the
  dispatcher, catalog, and handlers to LF; `.gitattributes` pins `*.pl` to LF and
  `*.cmd` to CRLF.
- **Bare `perl` in the Windows wrapper.** The `.cmd` invoked `@perl`, assuming
  `perl` is on the PATH seen by cmd.exe/ZCode. That is not guaranteed even when
  Perl is installed (Git for Windows bundles it under `usr/bin`, off the global
  PATH); on the GitHub `windows-latest` runner this made the hook fail to launch
  (rc 1, empty output), while the same code passed on a machine that happened to
  have Git's `usr/bin` on PATH. The wrapper now records the interpreter path
  resolved at deploy time (a gitignored, machine-local artifact) with a `perl`
  fallback.

## Acceptance gate

Do not mark this change complete until all tasks above are checked, the deployment and launch tests actually ran successfully on both operating systems, no user-owned ZCode entries are changed, FR 4.2 has a recorded runtime result (or an explicit documented blockage), and the final diff contains no secrets or temporary/local artifacts.