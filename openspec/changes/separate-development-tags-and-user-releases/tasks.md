## 1. Normative rules
- [x] 1.1 Align VERSIONING.md with the bump policy, including pre-1.0 behavior and no-bump cases.
- [x] 1.2 Rewrite releases.md to distinguish vX.Y.Z-dev.N checkpoints on develop from final vX.Y.Z releases on master.
- [x] 1.3 Align Manifest-init versioning and release templates.
- [x] 1.4 Document curated release notes, their structure, and explicit approval.

## 2. Validation and automation
- [x] 2.1 Add a read-only status command reporting VERSION, branch/commit, existing matching tags, next checkpoint sequence, and final-tag presence.
- [x] 2.2 Add explicit commands for annotated checkpoint and final tags with strict branch/version/uniqueness/ancestry checks. Commands create local tags only; pushing and GitHub Release publication remain separate explicit operations.
- [x] 2.3 Add tests for version parsing, checkpoint sequencing, annotated tag creation, malformed/reused tags, wrong branch, dirty worktree, release approval, and develop ancestry.
- [x] 2.4 Add CI validation for versioning behavior on Windows and Linux without publishing refs.

## 3. Verification
- [x] 3.1 Run the versioning regression suite and related installer regression checks on Windows and Linux.
- [x] 3.2 Run OpenSpec validation and required project CI checks.
- [x] 3.3 Review the final diff for consistency across rules, templates, scripts, tests, and workflows.

## Acceptance
- VERSION remains unchanged until a real bump decision is approved.
- No tag or GitHub Release is created by CI.
- No branch is merged automatically.
