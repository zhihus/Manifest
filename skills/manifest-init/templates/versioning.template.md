# VERSIONING.md

## Source and format
- VERSION is the single source of truth; exactly one X.Y.Z value per line.
- Git tags carry development/final status. Do not put a suffix in VERSION.
- Released versions must never be decreased or reused.

## Version bump policy
Classify accumulated changes since the previous final release:
- Breaking change: major.
- Backward-compatible feature: minor.
- Compatible bug fix: patch.
- Mixed changes: highest required level.
- Documentation-only, test-only, refactoring, or internal maintenance without user-visible behavior/compatibility impact: no bump.
- Commit count and elapsed time never determine a bump.

For 0.y.z projects, breaking changes and new public functionality increment y; compatible fixes increment z. Reset lower components to zero. Record the decision and rationale. A bump is explicit, not automatic for every commit.

## Development checkpoints
- Verified commits on develop may receive immutable annotated tags vX.Y.Z-dev.N.
- X.Y.Z must match VERSION; N is the next unused positive integer for that base.
- Checkpoints are technical references, not user releases. Do not create GitHub Releases for them.

## Final user releases
- An approved release receives an immutable annotated tag vX.Y.Z on master.
- The final tag uses the same base version as VERSION.
- Consumers derive the base version from VERSION; build metadata must not define another version.
