# Proposal: Separate development version tags from user releases

## Why
Current rules allow tags only on master and equate one tag with one user release. This prevents technical checkpoints on develop and conflates source versioning with publishing a user-facing release.

## Scope
- Separate immutable development checkpoint tags from final user-release tags.
- Define SemVer bump decisions and the role of VERSION.
- Keep develop as the integration branch and master as the approved release branch.
- Require curated notes for accumulated user-visible changes.
- Align project rules and Manifest-init templates.

## Out of scope
- Creating a user release or moving develop into master in this change.
- Automatically bumping the version for every commit.
- Rewriting history or creating retroactive tags.

The user explicitly authorized implementation of the versioning and tagging process. This branch may update documentation, templates, validation and automation. No merge to develop, change to master, version bump, or Git tag is authorized by this proposal.
