# releases.md

## Branches
- develop — ongoing development and integration.
- master — verified, approved user-release state.
- Work is prepared through OpenSpec changes and merged into develop.

## Commands (Manifest repository)
Run from the repository working tree:
- `python scripts/versioning.py status` — inspect VERSION, branch, commit and next checkpoint.
- `python scripts/versioning.py tag-checkpoint` — create the next local annotated checkpoint tag on develop.
- `python scripts/versioning.py tag-release --confirm-user-release` — create the final local annotated tag on master after explicit user approval and successful preflight.

The commands never push tags or publish GitHub Releases. Push and publication are separate explicit actions.

## Technical development checkpoint
1. Verify the current develop commit and ensure the worktree is clean.
2. Fetch tags from the configured remote before calculating the next sequence; stop if remote tag synchronization fails.
3. Confirm VERSION and determine the next unused checkpoint sequence across local and fetched remote tags.
4. Create an annotated tag vX.Y.Z-dev.N on that exact develop commit.
5. Push the tag when the checkpoint must be shared.
6. Do not create a GitHub Release. A checkpoint is a technical reference, not a user-facing release.

## User-facing release
1. Review accumulated changes since the previous final release.
2. Classify changes and explicitly approve the release scope and version with the user.
3. Prepare curated release notes covering capabilities, behavior changes, fixes, breaking changes, and migration/compatibility actions.
4. Verify develop and merge develop into master.
5. Verify the resulting master state.
6. Create an annotated immutable tag vX.Y.Z on master.
7. Publish a GitHub Release for that final tag with the approved notes.

## Rules
- Development tags: vX.Y.Z-dev.N on develop only.
- Final release tags: vX.Y.Z on master only.
- VERSION contains only X.Y.Z and is the source of the base version.
- A technical checkpoint does not imply user release approval.
- Never create a GitHub Release for a development checkpoint.
- Tags are immutable: never move, overwrite, delete, or reuse them.
- Stop if branch, VERSION, ancestry, sequence, or tag uniqueness cannot be verified.
- No merge, final tag, or GitHub Release without explicit user approval.
- No rebase, force-push, or direct commits to master.

## Release notes format
Use only applicable sections:
- Summary: what this release enables or improves.
- Added: new user-visible capabilities.
- Changed: behavior or workflow changes.
- Fixed: user-visible defects corrected.
- Breaking changes and migration: compatibility impact and required user actions.

Describe outcomes and user impact, not a raw commit list. Omit empty sections.
