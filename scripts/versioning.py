#!/usr/bin/env python3
"""Safe local Git tagging for development checkpoints and user releases.

Creates annotated local tags only. Never pushes tags or publishes GitHub Releases.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

VERSION_RE = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
CHECKPOINT_RE = re.compile(r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-dev\.([1-9][0-9]*)$")


class VersioningError(RuntimeError):
    pass


def run_git(root: Path, *args: str) -> str:
    result = subprocess.run(
        ["git", "-C", str(root), *args],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip()
        raise VersioningError(f"git {' '.join(args)} failed: {detail}")
    return result.stdout.strip()


def read_version(root: Path) -> str:
    path = root / "VERSION"
    try:
        raw = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise VersioningError(f"Cannot read VERSION: {exc}") from exc
    value = raw.strip()
    if not VERSION_RE.fullmatch(value) or raw not in (value, value + "\n"):
        raise VersioningError("VERSION must contain exactly one X.Y.Z value and at most one final newline")
    return value


def current_branch(root: Path) -> str:
    branch = run_git(root, "branch", "--show-current")
    if not branch:
        raise VersioningError("Detached HEAD is not allowed")
    return branch


def require_clean_worktree(root: Path) -> None:
    if run_git(root, "status", "--porcelain", "--untracked-files=normal"):
        raise VersioningError("Working tree is not clean; commit or remove changes first")


def checkpoint_sequence(version: str, tags: list[str]) -> int:
    prefix = f"v{version}-dev."
    numbers = []
    for tag in tags:
        if tag.startswith(prefix):
            match = CHECKPOINT_RE.fullmatch(tag)
            if not match:
                raise VersioningError(f"Malformed existing checkpoint tag: {tag}")
            numbers.append(int(match.group(4)))
    return max(numbers, default=0) + 1


def all_tags(root: Path) -> list[str]:
    return run_git(root, "tag", "--list").splitlines()


def sync_remote_tags(root: Path) -> None:
    remotes = run_git(root, "remote").splitlines()
    if not remotes:
        return
    if "origin" not in remotes:
        raise VersioningError("Remote origin is missing; cannot verify shared tag sequence")
    run_git(root, "fetch", "--tags", "--no-recurse-submodules", "origin")


def preflight(root: Path, kind: str) -> tuple[str, str, str]:
    version = read_version(root)
    branch = current_branch(root)
    head = run_git(root, "rev-parse", "HEAD")
    tags = all_tags(root)
    if kind == "checkpoint":
        if branch != "develop":
            raise VersioningError(f"Checkpoint tags require branch develop; current branch is {branch}")
        tag = f"v{version}-dev.{checkpoint_sequence(version, tags)}"
    elif kind == "release":
        if branch != "master":
            raise VersioningError(f"Final release tags require branch master; current branch is {branch}")
        branches = run_git(root, "branch", "--list").splitlines()
        if not any(item.strip().lstrip("* ").strip() == "develop" for item in branches):
            raise VersioningError("Local develop branch is missing; cannot verify release ancestry")
        ancestry = subprocess.run(
            ["git", "-C", str(root), "merge-base", "--is-ancestor", "develop", "HEAD"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        if ancestry.returncode:
            raise VersioningError("Current master does not contain the current develop commit")
        tag = f"v{version}"
    else:
        raise VersioningError(f"Unsupported tag kind: {kind}")
    if tag in tags:
        raise VersioningError(f"Tag already exists: {tag}")
    return version, head, tag


def create_tag(root: Path, kind: str, confirm: bool) -> None:
    require_clean_worktree(root)
    sync_remote_tags(root)
    version, head, tag = preflight(root, kind)
    if kind == "release" and not confirm:
        raise VersioningError("Final release requires --confirm-user-release after explicit user approval")
    message = f"Development checkpoint {tag}" if kind == "checkpoint" else f"Manifest user release {tag}"
    run_git(root, "tag", "-a", tag, "-m", message, head)
    print(f"Created local annotated tag {tag} at {head[:12]}")
    print("The tag was not pushed. No GitHub Release was published.")


def find_root(start: Path) -> Path:
    result = subprocess.run(
        ["git", "-C", str(start), "rev-parse", "--show-toplevel"],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode:
        raise VersioningError("Run this command inside a Git repository")
    return Path(result.stdout.strip())


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("status", "tag-checkpoint", "tag-release"))
    parser.add_argument("--confirm-user-release", action="store_true")
    args = parser.parse_args()
    try:
        root = find_root(Path.cwd())
        if args.command == "status":
            version = read_version(root)
            branch = current_branch(root)
            head = run_git(root, "rev-parse", "HEAD")
            tags = all_tags(root)
            next_n = checkpoint_sequence(version, tags)
            print(f"VERSION: {version}")
            print(f"Branch: {branch}")
            print(f"HEAD: {head}")
            print(f"Next development checkpoint: v{version}-dev.{next_n}")
            print(f"Final tag exists: {'yes' if f'v{version}' in tags else 'no'}")
            return 0
        kind = "checkpoint" if args.command == "tag-checkpoint" else "release"
        create_tag(root, kind, args.confirm_user_release)
        return 0
    except VersioningError as exc:
        print(f"versioning: BLOCKED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
