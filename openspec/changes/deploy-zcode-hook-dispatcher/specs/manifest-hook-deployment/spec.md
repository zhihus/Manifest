# manifest-hook-deployment Specification

## Purpose

Make the Manifest hook dispatcher deployable and launchable in ZCode: a
self-contained project-local deployment, a genuinely resolvable launch path,
cross-platform entry points, a complete skill package, and robust ownership
detection — so generated hooks actually run after Trust and the next session start (or a supported reload).

## ADDED Requirements

### Requirement: Project-local dispatcher deployment

The system MUST deploy the dispatcher, its approved handler root
(`hook-dispatch/`), and the catalog (`hook-catalog.json`) into the project's
`.zcode/hooks/` directory during install or sync. Deployment MUST be
idempotent: re-running install or sync leaves the deployed files and the
generated configuration unchanged when nothing else changed.

#### Scenario: Install deploys the dispatcher into the project

- WHEN a project with an effective Manifest hook is installed or synced
- THEN the dispatcher, `hook-dispatch/`, and `hook-catalog.json` are present under `<project>/.zcode/hooks/`

#### Scenario: Re-sync is idempotent

- WHEN install or sync is run a second time with no configuration change
- THEN the deployed files and the generated configuration remain unchanged

### Requirement: Self-locating dispatcher resolution

The deployed dispatcher MUST resolve its sibling `hook-dispatch/` and
`hook-catalog.json` from the project-local `.zcode/hooks/` location without any
PATH lookup, so that it launches correctly from the deployed location.

#### Scenario: Deployed dispatcher resolves its siblings

- WHEN the dispatcher is launched from `<project>/.zcode/hooks/`
- THEN it resolves `hook-dispatch/` and `hook-catalog.json` from that project-local location
- AND it does not depend on the dispatcher being on PATH

### Requirement: Genuinely resolvable launch path

The generated `.zcode/config.json` MUST reference the project-local dispatcher
through the ZCode template variable `${ZCODE_PROJECT_DIR}` (for example
`${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch`), not as a bare PATH
command and not as a machine-dependent absolute path. Public templates and
documentation MUST NOT contain machine-dependent absolute paths to the
dispatcher; they MAY reference the dispatcher generically or via the
`${ZCODE_PROJECT_DIR}` form.

#### Scenario: Generated config uses the project template variable

- WHEN the synchronizer writes a Manifest-owned entry
- THEN its `command` value is `${ZCODE_PROJECT_DIR}/.zcode/hooks/manifest-hook-dispatch` (Unix) or the `.cmd` form (Windows)
- AND no bare `manifest-hook-dispatch` PATH command is emitted

#### Scenario: Public templates carry no machine-dependent path

- WHEN a public template or document describes the dispatcher launch
- THEN it uses the `${ZCODE_PROJECT_DIR}` form or a generic reference
- AND it contains no machine-dependent absolute path

### Requirement: Cross-platform dispatcher launch

The system MUST provide OS-appropriate entry points that launch the dispatcher
via ZCode's `type: "process"` runner without a shell. On Unix the entry point
MUST be the Perl dispatcher with an executable shebang. On Windows the entry
point MUST be a `.cmd` wrapper that resolves Perl without relying on a bare
`perl` on PATH. The synchronizer MUST select the entry point matching the host
OS.

#### Scenario: Unix entry point launches the dispatcher

- WHEN a Unix host generates the configuration
- THEN the entry point is the Perl dispatcher with a shebang and executable bit
- AND ZCode can launch it via `type: "process"` without a shell

#### Scenario: Windows entry point launches the dispatcher

- WHEN a Windows host generates the configuration
- THEN the entry point is a `.cmd` wrapper that invokes the Perl dispatcher
- AND it resolves Perl via a recorded interpreter path with a `perl` fallback
- AND the dispatcher runs from the project-local location even when `perl` is not
  on the launching shell's PATH (Git for Windows bundles Perl under `usr/bin`,
  which is not on the global PATH by default)

#### Scenario: Paths with spaces and non-standard characters

- WHEN the project path contains spaces or non-standard characters
- THEN the generated entry point still resolves and the dispatcher launches correctly

### Requirement: Complete skill package

The skill package MUST include every hook script: the dispatcher, the handler
root, the catalog, and the sync, validate, and migrate scripts. SKILL.md's
Package section MUST list them so that an installed skill is complete and the
installer and synchronizer can locate them as siblings.

#### Scenario: Skill package contains all hook scripts

- WHEN the skill package is inspected
- THEN it contains the dispatcher, `hook-dispatch/`, `hook-catalog.json`, `hook-sync.pl`, `hook-validate.pl`, and `hook-migrate.pl`
- AND SKILL.md's Package section lists them

### Requirement: Explicit PreToolUse denial protocol

A policy denial from a PreToolUse handler MUST be returned as a successful
process-hook response (exit code 0) containing
`hookSpecificOutput.permissionDecision = "deny"` and a human-readable
`permissionDecisionReason`. A non-zero process exit is an execution error and
may trigger the configured `onError` fallback; it MUST NOT be used as the
normal policy-denial signal.

#### Scenario: Protected Manifest configuration write is denied

- WHEN a Write or Edit hook targets `manifest.yaml` or
  `manifest.yaml.checksum`
- THEN the handler returns a valid PreToolUse deny payload with exit code 0
- AND ZCode blocks the tool call while preserving the explicit denial reason

### Requirement: Robust ownership detection

The synchronizer MUST recognize a Manifest-owned entry by the dispatcher command
basename, regardless of path and extension (bare, `.pl`, or `.cmd`), together
with the stable hook-ID argument. It MUST update or delete only Manifest-owned
entries and MUST preserve foreign entries on both operating systems.

#### Scenario: Project-local dispatcher entry is recognized

- WHEN the synchronizer reads a configuration whose `command` is a project-local
  dispatcher path (Unix or Windows form)
- THEN it recognizes the entry as Manifest-owned by basename plus hook-ID
- AND it updates or deletes it without touching foreign entries