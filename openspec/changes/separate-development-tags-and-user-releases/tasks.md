## 1. Normative rules
- [ ] 1.1 Align VERSIONING.md with the bump policy, including pre-1.0 behavior and no-bump cases.
- [ ] 1.2 Rewrite releases.md to distinguish vX.Y.Z-dev.N checkpoints on develop from final vX.Y.Z releases on master.
- [ ] 1.3 Align Manifest-init versioning and release templates.
- [ ] 1.4 Document curated release notes and explicit approval.

## 2. Validation and automation
- [ ] 2.1 Add a read-only preflight reporting VERSION, branch/commit, matching tags, next checkpoint sequence, and eligibility.
- [ ] 2.2 Add explicit commands/scripts for annotated checkpoint and final tags with strict branch/version/uniqueness/ancestry checks.
- [ ] 2.3 Add tests for version parsing, bump classification, naming, sequence, wrong branch, collisions, and fail-closed behavior.
- [ ] 2.4 Add CI validation for version format and safe tag/branch consistency without publishing refs.

## 3. Verification
- [ ] 3.1 Run relevant script tests and repository verification on supported platforms.
- [ ] 3.2 Run OpenSpec validation and required CI checks.
- [ ] 3.3 Review consistency across rules, templates, scripts, tests, and workflows.
