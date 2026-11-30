# Manifest settings Specification

## Purpose

Define the single authoritative Manifest project configuration, its setting names, ownership boundaries, defaults, validation, and explicit migration.

## ADDED Requirements

### Requirement: Single authoritative Manifest configuration

All user-adjustable Manifest project settings MUST be stored in `.manifest/manifest.yaml`. Manifest MUST NOT create another file for the same settings.

#### Scenario: Canonical configuration

- WHEN a project is initialized
- THEN all Manifest-owned project settings are written to `.manifest/manifest.yaml`
- AND no parallel Manifest settings file is created

### Requirement: Integrity sidecar is not a settings file

The system MUST keep `.manifest/manifest.yaml.checksum` as integrity metadata only. It MUST NOT store user-adjustable settings in the sidecar.

#### Scenario: Checksum sidecar

- WHEN the configuration is created or migrated
- THEN the sidecar contains only the digest metadata for the exact configuration bytes

### Requirement: External tools retain their own configuration

Manifest MUST NOT merge native tool settings into its own YAML or replace the tools' configuration files.

#### Scenario: Tool configuration ownership

- WHEN Manifest initializes or updates a project
- THEN Todoing settings remain in `.todoing/config.toml`
- AND OpenSpec settings remain in `openspec/config.yaml`
- AND ZCode settings remain in `.zcode/config.json`
- AND Manifest hook policy remains in `.manifest/manifest.yaml`

### Requirement: Setting names identify their behavior

The v2 schema MUST use the canonical paths defined in the approved design. Every switch MUST have one documented effect and default. The undefined `checks.additional_gates.enabled` setting MUST NOT exist in v2.

#### Scenario: Explicit setting path

- WHEN a setting is read, written, reported, or validated
- THEN its canonical v2 path identifies the controlled component or operation

#### Scenario: Undefined gate

- WHEN a v2 configuration contains `checks.additional_gates`
- THEN validation fails and identifies the unsupported key

### Requirement: New project defaults

A newly initialized project MUST enable Todoing and OpenSpec integrations by default. Optional checks MUST default to disabled. Context-file installation switches MUST default to disabled. The Task Write Gate group, hook, and required prerequisites MUST use the approved enabled-by-default policy.

#### Scenario: New project defaults

- WHEN a new project is initialized without explicit overrides
- THEN both integrations are enabled
- AND optional checks and context-file installation switches are disabled
- AND the approved Task Write Gate chain is enabled

### Requirement: Explicit boolean values

Every switch MUST be represented by an explicit YAML boolean. Missing or malformed required values, unknown keys, duplicate identifiers, and unsupported hook references MUST fail validation with the exact configuration path. Values MUST NOT be coerced or silently defaulted for existing configurations.

#### Scenario: Invalid setting

- WHEN a required switch is absent or is not a YAML boolean
- THEN validation fails before any project or ZCode file is changed
- AND the error identifies the exact setting path

### Requirement: Context-file switches control installation only

Each supported context file MUST have its own `context_files.<id>.installation.enabled` switch. A false value MUST prevent installation of a missing template and MUST NOT delete, archive, or alter an existing file.

#### Scenario: Context file disabled

- WHEN a context-file installation switch is false
- THEN the installer does not create that file
- AND an existing file remains unchanged

### Requirement: ZCode hook policy has one source of truth

Manifest hook groups, individual hook switches, and dependencies MUST be stored in the canonical Manifest YAML. `.zcode/config.json` MUST contain only the generated native ZCode projection and foreign user-owned ZCode settings. Git hook installation controls MUST remain distinct from ZCode workspace hook groups.

#### Scenario: Hook synchronization

- WHEN Manifest synchronizes hooks
- THEN it reads the validated `hooks` section from `.manifest/manifest.yaml`
- AND updates only Manifest-owned entries in `.zcode/config.json`
- AND preserves foreign entries and unrelated ZCode settings

### Requirement: Explicit v1 migration

The system MUST provide an explicit, checksum-safe migration from format version 1 to version 2. Ordinary init, update, and hook synchronization MUST NOT migrate automatically.

#### Scenario: Valid v1 migration

- GIVEN a valid v1 configuration and matching checksum
- WHEN the user explicitly requests migration
- THEN all known settings are mapped to their v2 paths without changing their values
- AND the configuration and checksum are replaced atomically
- AND a migration report lists every mapping and any removed obsolete key

#### Scenario: Invalid or ambiguous v1 migration

- WHEN the checksum is invalid, a value cannot be mapped, or an enabled obsolete setting has no defined v2 behavior
- THEN migration stops without changing the original configuration or checksum
- AND reports the exact blocker

#### Scenario: Already migrated configuration

- WHEN migration is requested for a valid v2 configuration
- THEN it reports that the configuration is current
- AND leaves both files byte-identical

### Requirement: No loss of user settings during migration

Migration MUST preserve project metadata, all known switch values, and all existing hook preferences. It MUST NOT silently discard unknown settings or enabled obsolete controls.

#### Scenario: Unknown setting encountered

- WHEN migration encounters an unknown key or an enabled setting without a defined mapping
- THEN it stops and requests an explicit resolution
- AND retains the original files unchanged
