# releases.md

## Branches
- `develop`: ongoing development and integration.
- `master`: approved user-release state.

## Commands
- `python scripts/versioning.py status`: inspect version, commit and next checkpoint.
- `python scripts/versioning.py tag-checkpoint`: create local annotated `vX.Y.Z-dev.N` on `develop`.
- `python scripts/versioning.py tag-release --confirm-user-release`: create local annotated `vX.Y.Z` on `master` after explicit approval.
- Commands never push tags or publish GitHub Releases.

## Development checkpoint
1. Verify clean `develop` and successful checks.
2. Fetch tags from `origin`; stop if synchronization fails.
3. Choose the next unused `N` for the `VERSION` value.
4. Create annotated `vX.Y.Z-dev.N` on the exact commit; push only when sharing is intended.
5. Never publish a GitHub Release for a checkpoint.

## User release
1. Review accumulated changes since the previous final release.
2. Agree scope, SemVer version and curated release notes with the user.
3. Build: `{{BUILD_COMMAND}}`; verify: `{{VERIFICATION_STEPS}}`.
4. Merge verified `develop` into `master`; build and verify `master`.
5. Create annotated immutable `vX.Y.Z` on `master`.
6. Publish a GitHub Release with approved notes and artifact `{{RELEASE_ARTIFACT_PATH}}`.

## Rules
- `VERSION` is the sole `X.Y.Z` source; no independent build version.
- Breaking change → major; backward-compatible feature → minor; compatible fix → patch; mixed → highest.
- For `0.y.z`, new public functionality or breaking changes increment `y`; compatible fixes increment `z`.
- Docs/tests/refactoring/internal-only changes with no user impact: no bump.
- Bumps are explicit and based on accumulated changes, not commit count or elapsed time.
- Checkpoint tags belong only to `develop`; final tags only to `master`.
- Tags are immutable and never reused. Stop on branch, version, ancestry, sequence or uniqueness uncertainty.
- No final merge, final tag or GitHub Release without explicit user approval.
- No rebase, force-push or direct commits to `master`.
- Failed verification means no merge and no tag.
