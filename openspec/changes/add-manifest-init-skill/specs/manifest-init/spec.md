## MODIFIED Requirements

### Requirement: Init entry point performs the connection cycle

The system MUST provide one command that analyzes the project, confirms new metadata, validates integrity, adds missing items, and reports installed, preserved, and pending components.

#### Scenario: New project

- WHEN initialization runs in a Git project without Manifest files and the user confirms the proposed metadata
- THEN the Manifest configuration is created with Todoing and OpenSpec enabled by default
- AND only missing component scaffolding and explicitly enabled context files are created
- AND the final report lists every created item

### Requirement: Configuration is stable and never auto-overwritten

The system MUST preserve a valid existing configuration and checksum byte-for-byte. Existing .manifest/ does not block additive installation of missing files; it blocks only unsafe or unsupported configuration changes.

#### Scenario: Existing configuration is preserved

- GIVEN a valid existing Manifest configuration and matching checksum
- WHEN initialization adds a missing component
- THEN the configuration and checksum remain byte-identical
- AND only the missing component files are added

### Requirement: Final report is produced on every completed run

The system MUST report installed items, preserved existing items, pending external prerequisites, and conflicts separately.

#### Scenario: Completed initialization report

- WHEN initialization completes with a mixture of installed, preserved, and pending items
- THEN each item is listed under its corresponding report category
- AND conflicts are reported separately from pending prerequisites

## ADDED Requirements

### Requirement: Additive and idempotent connection

New projects receive the complete mandatory context and enabled component scaffolding. Existing projects receive only missing items. No existing file is automatically overwritten, merged, archived, or deleted.

#### Scenario: Additive idempotent installation

- GIVEN a project contains some but not all required Manifest files
- WHEN initialization runs
- THEN only missing files are installed
- AND a repeated run creates no duplicates or content changes

### Requirement: Todoing bootstrap remains non-destructive

The skill MUST NOT download the Todoing binary or initialize over an existing store or legacy task data.

#### Scenario: Existing Todoing data

- GIVEN a Todoing store or legacy task data already exists
- WHEN the skill performs bootstrap checks
- THEN it preserves the existing data byte-for-byte
- AND reports any required migration or compatibility action without initializing over it
