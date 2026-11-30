# Design: Development checkpoints and user releases

## Decisions
1. Root VERSION remains the single source of truth for the SemVer base version and contains only X.Y.Z. Development suffixes exist only in Git tag names.
2. A development checkpoint is an immutable annotated tag on develop named vX.Y.Z-dev.N. N is the next unused positive integer for that base version.
3. A final user release is an immutable annotated tag vX.Y.Z on master.
4. Development and final tags share the same SemVer base. The final tag supersedes the prerelease sequence; it never reuses or moves a tag.
5. Do not bump for every commit. Classify accumulated changes since the previous final release: breaking change → major; backward-compatible feature → minor; compatible fix → patch; mixed → highest required level. If there is no version-relevant behavior change, keep the version unchanged.
6. For 0.y.z, breaking changes and new public functionality increment y; compatible fixes increment z. Commit count does not determine the bump.
7. Update VERSION on develop before the next checkpoint when a bump is required. Never decrease or reuse a final released version. Record the decision and rationale.
8. A user release is a curated set of accumulated user-visible changes. Notes describe capabilities, behavior changes, fixes, compatibility and migration information; they do not merely reproduce commit messages.
9. User release flow: verify develop; obtain explicit user approval of scope and version; merge develop into master; verify master; create final annotated tag; publish GitHub Release notes. No automatic publication from a development checkpoint.
10. Development checkpoint flow: verify develop; confirm VERSION and next checkpoint sequence; create annotated tag vX.Y.Z-dev.N on that exact commit. Do not create a GitHub Release.
11. Tags are immutable. Never move, overwrite, or delete a published tag. Corrections require a new sequence or version.
12. Existing VERSION=0.1.0 is not changed by this change. Do not fabricate historical tags. Create the first checkpoint only after this process is merged and a verified commit is selected.

## Safeguards
- Development tags only on develop; final tags only on master.
- Tag base must match VERSION.
- Derive the next sequence from existing tags; never guess or reuse it.
- Final release requires explicit user approval.
- If branch ancestry, version consistency, or sequence cannot be verified, stop without creating a tag.
