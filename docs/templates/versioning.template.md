# VERSIONING.md

## Source and format
- Root VERSION is the single source of truth; exactly one X.Y.Z value per line.
- Git tags carry development/final status. Do not put a suffix in VERSION.
- Do not maintain independent project versions in build metadata.

## Version bump policy
Classify accumulated changes since the previous final user release, not individual commits:
- Breaking change: major.
- Backward-compatible user-facing feature: minor.
- Compatible bug fix: patch.
- Mixed changes: highest required level.
- Documentation-only, test-only, refactoring, or internal maintenance with no user-visible behavior/compatibility impact: no bump.
- Commit count and elapsed time never determine a bump.

For 0.y.z projects, apply SemVer pre-1.0 policy consistently: breaking changes and new public functionality increment y; compatible fixes increment z. Reset lower components to zero after a bump. Record the decision and rationale when preparing a checkpoint or release.

Released versions must never be decreased or reused. A version bump is an explicit reviewed change to VERSION; do not bump automatically on every commit.

## Development checkpoints
- Verified commits on develop may receive immutable annotated tags: vX.Y.Z-dev.N.
- X.Y.Z must match VERSION. N is the next unused positive integer for that base version.
- Checkpoint tags record technical states. They are not user releases and must not create GitHub Releases.
- Multiple checkpoints may exist for one base version.

## Final user releases
- An approved release receives an immutable annotated tag vX.Y.Z on master.
- The final tag uses the same base version as VERSION and supersedes the corresponding development checkpoints.
- A final version is never tagged on develop. A development checkpoint is never tagged on master.

## Consumers
- Consumers derive the base version from VERSION.
- Platform/build metadata must not define an independent version.
