# Proposal: Deploy the Manifest hook dispatcher

## Why

The hook configuration model and synchronizer are complete, but the generated
`.zcode/config.json` references the bare command `manifest-hook-dispatch`,
which is not on PATH, and the installed skill ships only `install.sh` without
the hook scripts. As a result, even after Trust approval and `/reload`, ZCode
cannot actually launch the dispatcher, so no Manifest hook runs. This is the
deployment gap that blocks runtime verification (FR 5.3 of
`configure-zcode-hook-groups`).

## Scope

- Deploy the dispatcher, its approved handler root, and the catalog into the
  project's `.zcode/hooks/` directory so each project is self-contained.
- Generate a genuinely resolvable launch path using the ZCode template
  variable `${ZCODE_PROJECT_DIR}`, not a bare PATH command and not a
  machine-dependent absolute path in public templates or documentation.
- Provide cross-platform entry points (Unix Perl script, Windows `.cmd`
  wrapper) launchable via ZCode's `type: "process"` without a shell.
- Complete the skill package so every hook script is installed together with
  the skill.
- Harden ownership detection so project-local dispatcher entries are
  recognized on both operating systems.
- Add tests for install, update, command resolution, and dispatcher launch on
  Windows and Linux, including paths with spaces and non-standard characters.

## Out of scope

- Changing user-owned ZCode settings or unrelated projects.
- Creating a GitHub Release.
- A background service or daemon.
- Rewriting the hook configuration model or the dispatcher's protocol.

## Authorization

The user explicitly authorized this work on the `develop` branch. It resolves
the deployment gap surfaced by FR 5.3 and must not mark FR 5.3 complete until
runtime is actually confirmed on an installed ZCode.