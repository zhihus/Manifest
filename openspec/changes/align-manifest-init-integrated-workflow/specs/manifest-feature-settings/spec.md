# Spec Delta: Manifest feature settings

## ADDED Requirements

### Requirement: Integrated workflow requires both components

Ordinary project changes MUST use both Todoing and OpenSpec. A disabled,
missing, or incompatible component MUST block the integrated workflow.

#### Scenario: Disabled component blocks ordinary work

- WHEN either Todoing or OpenSpec is disabled, missing, or incompatible
- THEN the agent stops before modifying project files
- AND reports the missing prerequisite
- AND does not fall back to Todoing-only or OpenSpec-only task management
