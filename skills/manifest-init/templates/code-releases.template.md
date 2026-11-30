# releases.md

## Branches
- develop — ongoing development and integration.
- master — verified, approved user-release state.

## Technical development checkpoint
1. Verify develop and ensure the worktree is clean.
2. Fetch tags from the configured origin; stop if synchronization fails. Confirm VERSION and the next unused checkpoint sequence across local and fetched remote tags.
3. Create an annotated tag vX.Y.Z-dev.N on the exact develop commit.
4. Push the tag when it must be shared.
5. Do not create a GitHub Release for a checkpoint.

## User-facing release
1. Review accumulated changes since the previous final release.
2. Classify changes and obtain explicit user approval of scope and version.
3. Prepare curated notes covering capabilities, behavior changes, fixes, breaking changes, and migration/compatibility.
4. Verify develop; merge develop into master.
5. Verify master; create an annotated immutable tag vX.Y.Z on master.
6. Publish a GitHub Release for the final tag with approved notes.

## Rules
- vX.Y.Z-dev.N tags belong to develop; vX.Y.Z final tags belong to master.
- VERSION contains only X.Y.Z and is the source of the base version.
- Checkpoints are not user releases.
- Never move, overwrite, delete, or reuse a tag.
- Stop if branch, version, ancestry, sequence, or uniqueness cannot be verified.
- No final merge, tag, or GitHub Release without explicit user approval.
- No rebase, force-push, or direct commits to master.

## Release notes format

Use only applicable sections:
- Summary: what this release enables or improves.
- Added: new user-visible capabilities.
- Changed: behavior or workflow changes.
- Fixed: user-visible defects corrected.
- Breaking changes and migration: compatibility impact and required user actions.

Describe outcomes and user impact, not a raw commit list. Omit empty sections.
