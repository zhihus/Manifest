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
- [ ] FR 4.2 Verify the complete hook lifecycle in the installed ZCode 4.0.0 runtime: Trust approval, SessionStart, and PreToolUse allow/deny. Record the exact version and observed results. ZCode 4.0.0 does not provide `/reload`; use a new app-server session to verify that the generated configuration is loaded. Do NOT mark complete without observing the actual ZCode events and tool decisions.
  Maps to scenarios: Install deploys the dispatcher into the project; Unix entry point launches the dispatcher; Windows entry point launches the dispatcher

  **Runtime evidence (2026-12-01; before the protocol correction below).**
  - ZCode `4.0.0.10870`, CLI `0.18.0`.
  - Trust: `zcode hooks trust grant` returned
    `workspace_hooks_trusted_persistent`; exactly two Manifest hooks were
    discovered and trusted.
  - SessionStart: app-server session emitted `session_start_hooks`; the
    `session/project_context` handler completed successfully.
  - PreToolUse allow: a real Write to `temp/fr42/evidence/allow.txt` completed.
  - PreToolUse deny: a real Write to `temp/fr42/evidence/manifest.yaml` was
    blocked and the target was not created. The initial implementation returned
    exit 2, so ZCode surfaced a generic hook error rather than the handler's
    explicit denial reason.
  - CLI `zcode --prompt` disables workspace hooks in this version; app-server
    is the supported tested runtime path.
  - ZCode 4.0.0 has no `/reload` command. The app-server test used a new
    session, which is the version-appropriate configuration refresh mechanism.

  **Required retest after the protocol correction:** repeat PreToolUse allow
  and deny through app-server and confirm that deny is returned as a structured
  permission decision with the explicit reason, not as a generic hook error.
  Keep this task unchecked until that retest passes.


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

Do not mark this change complete until all tasks above are checked, the deployment and launch tests pass on Windows and Linux, no user-owned ZCode entries are changed, FR 4.2 has successful post-fix runtime evidence from ZCode 4.0.0, and the final diff contains no secrets or temporary/local artifacts.

## 6. Runtime/deployment findings fixed after live verification

- **Test fixtures leaked into consumer projects.** The synchronizer recursively
  copied the entire source handler directory, including `fixture_handler.pl`
  and `sleep_handler.pl`. Deployment now copies only handler basenames listed
  in the production catalog. Re-sync removes only unchanged copies of those two
  known legacy fixtures and preserves unrelated files in the project-local
  handler directory.
- **Structured deny was reported as a generic hook error.** The write guard
  emitted the correct `permissionDecision: deny` JSON but exited 2. ZCode 4.0.0
  treats a non-zero hook exit as execution failure and applies `onError: deny`,
  hiding the explicit policy reason. The handler now exits 0 with the structured
  deny payload; non-zero remains reserved for execution errors. Tests assert
  both the decision and the reason.
