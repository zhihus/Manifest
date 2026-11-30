# Design: Deploy the Manifest hook dispatcher

## Problem

The synchronizer writes the bare command `manifest-hook-dispatch` into
`.zcode/config.json`. That name is not on PATH, so ZCode cannot resolve it.
The installed skill also lacks the hook scripts. Both must be fixed so the
dispatcher actually launches.

## Decisions

1. **Project-local, self-contained deployment.** During install or sync, the
   synchronizer copies the dispatcher, its approved handler root
   (`hook-dispatch/`), and the catalog (`hook-catalog.json`) into the
   project's `.zcode/hooks/` directory. The dispatcher is self-locating
   (`__FILE__`), so from the project-local location it finds its sibling
   `hook-dispatch/` and `hook-catalog.json` without any PATH lookup. Each
   project becomes self-contained for hooks; nothing depends on the dispatcher
   being on PATH or on the skill's install location.

2. **Genuinely resolvable launch path via `${ZCODE_PROJECT_DIR}`.** The
   generated `.zcode/config.json` references the project-local dispatcher
   through the ZCode template variable `${ZCODE_PROJECT_DIR}`:
   - Unix: `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch`
   - Windows: `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch.cmd`
   ZCode expands `${ZCODE_PROJECT_DIR}` at hook-run time, so the path is
   genuinely resolvable and **not machine-dependent**. No machine-dependent
   absolute path is written into public templates or documentation; the
   generated config is a gitignored, machine-local artifact that carries the
   resolvable project-relative path.

3. **Cross-platform entry points, no shell.** Two project-local entry points
   are deployed:
   - Unix: `manifest-hook-dispatch` — the Perl dispatcher carrying a
     `#!/usr/bin/env perl` shebang and the executable bit. ZCode's
     `type: "process"` runs it directly (no shell).
   - Windows: `manifest-hook-dispatch.cmd` — a batch wrapper that invokes the
     Perl dispatcher. ZCode runs the `.cmd` via cmd.exe.
   The Windows wrapper resolves Perl robustly: it records the interpreter path
   resolved at deploy time (a gitignored, machine-local artifact) and falls
   back to `perl`. A bare `@perl` is not sufficient, because cmd.exe (and
   therefore ZCode) does not necessarily see `perl` on PATH even when Perl is
   installed (Git for Windows bundles it under `usr/bin`, off the global PATH).
   The synchronizer detects the host OS and writes the OS-appropriate command.
   Because `.zcode/config.json` is gitignored and regenerated per machine, the
   OS-specific command is always correct for the current machine.

4. **Complete skill package.** The skill package MUST ship every hook script:
   the dispatcher, the handler root, the catalog, and the sync/validate/migrate
   scripts. The installer and synchronizer rely on these being siblings of
   `hook-sync.pl` (located via `__FILE__`). SKILL.md's Package section lists
   them so the installed skill is complete.

5. **Robust ownership detection.** The synchronizer recognizes a Manifest-owned
   entry by the dispatcher command basename regardless of path and extension
   (bare, `.pl`, `.cmd`) plus the stable hook-ID argument. This lets it update
   and delete project-local dispatcher entries on both operating systems
   without touching foreign entries.

6. **No bare-PATH dependency.** The dispatcher is never referenced as a bare
   PATH command. It is always referenced by a resolvable project-relative path
   under `${ZCODE_PROJECT_DIR}`.

## Deployment layout

```
<project>/
  .zcode/
    config.json            # generated, gitignored; command uses ${ZCODE_PROJECT_DIR}
    hooks/
      manifest-hook-dispatch.pl    # Perl dispatcher (self-locating)
      manifest-hook-dispatch       # Unix entry point (shebang + exec bit)
      manifest-hook-dispatch.cmd   # Windows entry point (batch wrapper)
      hook-catalog.json            # approved handler catalog
      hook-dispatch/               # approved handler root
        project_context.pl
        manifest_config_write_guard.pl
        ...
```

## Configuration shape (generated)

```json
{
  "hooks": {
    "enabled": true,
    "events": {
      "SessionStart": [
        { "hooks": [ {
          "type": "process",
          "command": "${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch",
          "args": ["session/project_context", "60000"],
          "enabled": true
        } ] }
      ]
    }
  }
}
```

On Windows the `command` value ends in `.cmd` instead.

## Boundaries

- The dispatcher protocol, catalog, and handler-root constraint are unchanged;
  this change only makes the dispatcher deployable and launchable.
- The hook configuration model and validation are unchanged.
- No user-owned ZCode entries are modified; only Manifest-owned entries are
  written.