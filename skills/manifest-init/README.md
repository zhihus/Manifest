# Manifest Init

Standalone skill for connecting Manifest to Git projects and managing the integrated Todoing/OpenSpec workflow after connection. Context files are individually selectable and none are installed by default.

## Modes

- **Connection:** initialize or repair a Manifest connection without overwriting existing data. New projects enable Todoing and OpenSpec by default.
- **Runtime:** prepare and manage linked Todoing tasks and OpenSpec changes after connection. Both components are required for ordinary project changes; there is no Todoing-only or OpenSpec-only fallback.

## Layout

- SKILL.md — agent workflow and safety contract.
- scripts/install.sh — additive installer.
- templates/ — standalone copies of approved project templates.
- references/todoing-bootstrap.md — non-destructive Todoing bootstrap contract.
- references/todoing-agent-workflow.md — integrated Todoing/OpenSpec task lifecycle.
- tests/ — installer and hook regression suite.

## Use

Run `bash scripts/install.sh --project /path/to/project` from the package directory. The target must be a Git work tree. Todoing and OpenSpec are enabled by default for new projects; either may be explicitly disabled during first-time initialization, but ordinary project changes require both. Context files are individually selectable, for example `--context-file agents=enabled`; all are disabled by default. Existing files and configuration are never overwritten.
