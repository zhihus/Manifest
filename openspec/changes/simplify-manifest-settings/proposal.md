# Simplify Manifest settings

## Why

Manifest already declares `.manifest/manifest.yaml` as its sole project-level configuration, but the implementation and documentation disagree about its contents, defaults, and hook settings. Several setting names are vague, and one setting (`additional_gates`) does not identify a concrete behavior.

This change establishes one authoritative Manifest configuration, makes setting names describe their effects, and separates Manifest policy from configuration owned by external tools.

## Scope

- Define one canonical Manifest settings file: `.manifest/manifest.yaml`.
- Keep the checksum sidecar as integrity metadata, not as a second settings file.
- Keep native Todoing, OpenSpec, and ZCode configuration files separate.
- Normalize and clarify Manifest setting names and nesting.
- Include the ZCode hook configuration in the canonical Manifest file.
- Align defaults and documentation, including the approved Todoing/OpenSpec defaults.
- Define explicit, checksum-safe migration from the current format.
- Update the initializer, validators, hook synchronizer, skill, runbooks, and tests to use one schema.

## Out of scope

- Merging or rewriting Todoing's `.todoing/config.toml`, OpenSpec's `openspec/config.yaml`, or ZCode's `.zcode/config.json`.
- Changing the behavior of Todoing, OpenSpec, or ZCode.
- Automatically migrating existing project configurations during ordinary initialization.
- Implementing new hooks or new workflow gates beyond the already approved Task Write Gate and its prerequisites.

## Expected result

There is exactly one source of truth for Manifest-owned project settings. Native tool configuration remains in the owning tool's file. Every setting has one clear meaning, one canonical path, a documented default, and a test.
