# Spec Delta: Manifest feature settings

## ADDED Requirements

### Requirement: Independent component switches

The configuration MUST define independent boolean switches for Todoing and
OpenSpec. Both MUST default to enabled for newly initialized projects.
Disabling one switch MUST NOT implicitly change the other.

#### Scenario: Initial component defaults

- WHEN a new project is initialized without component overrides
- THEN Todoing and OpenSpec are both enabled

#### Scenario: Independent explicit selection

- WHEN the user explicitly disables one component during first initialization
- THEN only that component's switch is false
- AND the other component's switch retains its selected value

### Requirement: Integrated workflow requires both components

Ordinary project changes MUST use both Todoing and OpenSpec. A disabled,
missing, or incompatible component MUST block the integrated workflow.

#### Scenario: Disabled component blocks ordinary work

- GIVEN either Todoing or OpenSpec is disabled, missing, or incompatible
- WHEN the agent is asked to make an ordinary project change
- THEN it stops before modifying project files
- AND reports the missing prerequisite
- AND does not fall back to Todoing-only or OpenSpec-only task management
