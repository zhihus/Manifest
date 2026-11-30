# manifest-versioning-and-releases Specification

## Purpose
Define SemVer version decisions, immutable development checkpoint tags, and curated user releases.

## ADDED Requirements

### Requirement: Single version source
The project MUST use root VERSION as the sole source of its SemVer base version. It MUST contain exactly one X.Y.Z value. Development suffixes MUST exist only in Git tag names.

#### Scenario: Read project version
- WHEN a tool or maintainer needs the project version
- THEN it reads VERSION and does not infer a separate version from package metadata or history.

### Requirement: Explicit version bump decision
The project MUST classify accumulated changes since the previous final release before changing VERSION. Breaking changes require major; backward-compatible features require minor; compatible fixes require patch; mixed changes use the highest required level. Changes without version-relevant behavior MUST NOT force a bump. For 0.y.z, breaking changes and new public functionality increment y; compatible fixes increment z. Commit count MUST NOT determine the bump.

#### Scenario: No version-relevant change
- WHEN accumulated changes are documentation-only, test-only, or internal maintenance without user-visible behavior changes
- THEN VERSION may remain unchanged
- AND the decision is recorded when preparing a checkpoint or release.

#### Scenario: Accumulated feature and fix changes
- WHEN changes include a compatible feature and compatible fixes
- THEN the feature-level bump is applied.

### Requirement: Development checkpoint tags
The project MUST support immutable annotated development tags on develop using vX.Y.Z-dev.N. The base MUST match VERSION and N MUST be the next unused positive integer for that base. A development checkpoint MUST NOT be published as a GitHub Release.

#### Scenario: Create development checkpoint
- WHEN a verified develop commit is selected
- THEN the system creates the next annotated vX.Y.Z-dev.N tag on that exact commit
- AND no GitHub Release is published.

#### Scenario: Reject invalid checkpoint
- WHEN the branch is not develop, the base differs from VERSION, or the tag exists
- THEN creation is rejected without changing any ref.

### Requirement: Final user-release tags
A final release MUST use an immutable annotated vX.Y.Z tag on master. It MUST match VERSION and be created only after explicit user approval, successful verification on develop, merge to master, and successful verification on master.

#### Scenario: Publish approved release
- WHEN the user approves the release scope and version and all checks pass
- THEN develop is merged into master, master is verified, the final tag is created, and a GitHub Release is published with curated notes.

#### Scenario: Missing approval or failed verification
- WHEN approval is missing or verification fails
- THEN merge, final tag, and GitHub Release MUST NOT be created.

### Requirement: Curated user-facing release notes
Every GitHub user release MUST describe accumulated user-visible capabilities, behavior changes, fixes, breaking changes, and migration requirements. Notes MUST NOT consist solely of raw commit messages. Development checkpoint tags MUST NOT create GitHub Releases.

#### Scenario: Release notes summarize user impact
- WHEN a final user release is prepared
- THEN its notes summarize the approved changes and relevant user actions
- AND empty sections are omitted rather than filled with commit lists

### Requirement: Immutable and non-reusable tags
Published tags MUST NOT be moved, overwritten, or reused. A collision MUST stop the process and require a new sequence or version.

#### Scenario: Tag name already exists
- WHEN the requested checkpoint or final tag already exists
- THEN the process reports the existing tag and refuses to change it
- AND no tag is created, deleted, or moved

### Requirement: Safe version and branch consistency
Before creating any tag, the process MUST verify current branch, commit ancestry, VERSION, tag format, and uniqueness. If any check is inconclusive, it MUST stop without modifying repository refs.

#### Scenario: Branch or version precondition fails
- WHEN the current branch is not permitted, VERSION is malformed, or required ancestry cannot be proven
- THEN the process reports the failed precondition
- AND no repository ref is modified
