"""Fixtures for the gate tests.

Every test builds a throwaway checkout instead of asserting against the real
tree: the gates read files through git, so `Tree.write()` records what the test
wrote and `Tree.commit()` makes it visible to `git ls-files`. The paths the
gates print are repo-relative, which is what the assertions compare.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from devchecks.repo import Repo  # noqa: E402


class Tree:
    """A scratch checkout under `tmp_path`."""

    def __init__(self, root: Path) -> None:
        self.root = root
        self.git("init", "-q")
        self.git("config", "user.email", "gate@example.invalid")
        self.git("config", "user.name", "gate test")

    def git(self, *args: str) -> subprocess.CompletedProcess[bytes]:
        return subprocess.run(
            ["git", *args],
            cwd=self.root,
            capture_output=True,
            check=True,
        )

    def write(self, rel: str, content: str = "") -> Path:
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        return path

    def link(self, rel: str, target: str) -> Path:
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(target)
        return path

    def commit(self, message: str = "fixture") -> None:
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    @property
    def repo(self) -> Repo:
        return Repo(self.root.resolve())


@pytest.fixture
def tree(tmp_path: Path) -> Tree:
    return Tree(tmp_path)


@pytest.fixture
def plain(tmp_path: Path) -> Path:
    """A directory that is not a git work tree."""
    return tmp_path
