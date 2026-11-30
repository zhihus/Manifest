#!/usr/bin/env python3
"""Regression tests for Manifest's guarded Git tag commands."""
from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import versioning  # noqa: E402


class VersioningTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.git("init", "-b", "develop")
        self.git("config", "user.name", "Manifest Tests")
        self.git("config", "user.email", "manifest-tests@example.invalid")
        (self.root / "VERSION").write_text("0.1.0\n", encoding="utf-8")
        (self.root / "tracked.txt").write_text("baseline\n", encoding="utf-8")
        self.git("add", "VERSION", "tracked.txt")
        self.git("commit", "-m", "chore: initialize test repository")

    def tearDown(self) -> None:
        self.temp.cleanup()

    def git(self, *args: str) -> str:
        result = subprocess.run(
            ["git", "-C", str(self.root), *args],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        if result.returncode:
            raise AssertionError(result.stderr)
        return result.stdout.strip()

    def test_version_parser_rejects_non_semver(self) -> None:
        self.assertEqual(versioning.read_version(self.root), "0.1.0")
        (self.root / "VERSION").write_text("v0.1.0\n", encoding="utf-8")
        with self.assertRaises(versioning.VersioningError):
            versioning.read_version(self.root)

    def test_checkpoint_tag_requires_three_complete_semver_components(self) -> None:
        self.assertIsNotNone(versioning.CHECKPOINT_RE.fullmatch("v0.1.0-dev.1"))
        self.assertIsNone(versioning.CHECKPOINT_RE.fullmatch("v0.1.-dev.1"))
        self.assertIsNone(versioning.CHECKPOINT_RE.fullmatch("v0.1.0-dev.0"))

    def test_checkpoint_sequence_uses_next_unused_number(self) -> None:
        tags = ["v0.1.0-dev.1", "v0.1.0-dev.3", "v0.2.0-dev.1"]
        self.assertEqual(versioning.checkpoint_sequence("0.1.0", tags), 4)

    def test_checkpoint_tag_is_annotated_and_targets_head(self) -> None:
        versioning.create_tag(self.root, "checkpoint", False)
        self.assertEqual(self.git("tag", "--list"), "v0.1.0-dev.1")
        self.assertEqual(self.git("cat-file", "-t", "v0.1.0-dev.1"), "tag")
        self.assertEqual(
            self.git("rev-parse", "v0.1.0-dev.1^{commit}"),
            self.git("rev-parse", "HEAD"),
        )

    def test_checkpoint_sequence_includes_fetched_remote_tags(self) -> None:
        remote = self.root.parent / f"{self.root.name}-remote.git"
        subprocess.run(["git", "init", "--bare", str(remote)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.git("remote", "add", "origin", str(remote))
        self.git("tag", "-a", "v0.1.0-dev.1", "-m", "shared checkpoint")
        self.git("push", "origin", "v0.1.0-dev.1")
        self.git("tag", "-d", "v0.1.0-dev.1")
        versioning.create_tag(self.root, "checkpoint", False)
        self.assertIn("v0.1.0-dev.2", self.git("tag", "--list").splitlines())

    def test_checkpoint_rejects_wrong_branch(self) -> None:
        self.git("switch", "-c", "feature/test")
        with self.assertRaises(versioning.VersioningError):
            versioning.preflight(self.root, "checkpoint")

    def test_checkpoint_rejects_dirty_worktree(self) -> None:
        (self.root / "tracked.txt").write_text("changed\n", encoding="utf-8")
        with self.assertRaises(versioning.VersioningError):
            versioning.create_tag(self.root, "checkpoint", False)

    def test_malformed_checkpoint_tag_fails_closed(self) -> None:
        self.git("tag", "v0.1.0-dev.invalid")
        with self.assertRaises(versioning.VersioningError):
            versioning.checkpoint_sequence("0.1.0", self.git("tag", "--list").splitlines())

    def test_existing_final_tag_is_never_reused(self) -> None:
        self.git("tag", "-a", "v0.1.0", "-m", "existing")
        self.git("branch", "master")
        self.git("switch", "master")
        with self.assertRaises(versioning.VersioningError):
            versioning.preflight(self.root, "release")

    def test_final_tag_requires_explicit_confirmation(self) -> None:
        self.git("branch", "master")
        self.git("switch", "master")
        with self.assertRaises(versioning.VersioningError):
            versioning.create_tag(self.root, "release", False)
        self.assertEqual(self.git("tag", "--list"), "")

    def test_final_tag_requires_develop_ancestor(self) -> None:
        self.git("branch", "master")
        self.git("switch", "master")
        self.git("switch", "develop")
        (self.root / "tracked.txt").write_text("new develop commit\n", encoding="utf-8")
        self.git("add", "tracked.txt")
        self.git("commit", "-m", "feat: add develop change")
        self.git("switch", "master")
        with self.assertRaises(versioning.VersioningError):
            versioning.preflight(self.root, "release")

    def test_final_tag_is_created_only_on_master(self) -> None:
        self.git("branch", "master")
        self.git("switch", "master")
        versioning.create_tag(self.root, "release", True)
        self.assertEqual(self.git("cat-file", "-t", "v0.1.0"), "tag")
        self.assertEqual(self.git("rev-parse", "v0.1.0^{commit}"), self.git("rev-parse", "HEAD"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
