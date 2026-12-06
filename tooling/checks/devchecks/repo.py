"""Repository access shared by the gates.

Gates only read the tree. File discovery goes through `git ls-files` (or a
plain walk where the gate is about untracked files too), so ignored scratch
(`result/`, `nix/`, `.agent/tmp/`) can never reach a report.
"""

from __future__ import annotations

import subprocess
from dataclasses import dataclass
from pathlib import Path


def _git(cwd: Path, *args: str) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(
        ["git", *args],
        cwd=cwd,
        capture_output=True,
        check=False,
    )


@dataclass(frozen=True)
class Repo:
    """A checkout the gates run against."""

    root: Path

    @classmethod
    def resolve(cls, override: str | None = None) -> "Repo":
        """Return the `$1` override, else the git top level, else the cwd.

        Same precedence as the `repo_root` shell helper this replaces.
        """
        if override:
            return cls(Path(override).resolve())
        probe = _git(Path.cwd(), "rev-parse", "--show-toplevel")
        if probe.returncode == 0 and probe.stdout.strip():
            return cls(Path(probe.stdout.decode().strip()).resolve())
        return cls(Path.cwd().resolve())

    def is_git(self) -> bool:
        return (
            _git(self.root, "rev-parse", "--is-inside-work-tree").returncode
            == 0
        )

    def path(self, rel: str) -> Path:
        return self.root / rel

    def text(self, rel: str) -> str:
        """Read a repo-relative file as text, replacement-friendly."""
        return (self.root / rel).read_text(encoding="utf-8", errors="replace")

    def tracked(self, *pathspecs: str, existing: bool = True) -> list[str]:
        """Repo-relative tracked paths matching the pathspecs.

        `existing=True` drops files deleted in the working tree but still in
        the index: handing those to a parser aborts the run with a misleading
        "No such file" instead of the diagnostic the gate is about.
        """
        if not pathspecs:
            pathspecs = ("--",)
        args = ["ls-files", "-z"]
        args.extend(pathspecs)
        proc = _git(self.root, *args)
        if proc.returncode != 0:
            return []
        names = [n for n in proc.stdout.decode().split("\0") if n]
        if existing:
            names = [n for n in names if (self.root / n).is_file()]
        return names

    def changed(self, *pathspecs: str) -> list[str]:
        """Paths that differ from HEAD (staged and unstaged)."""
        proc = _git(self.root, "diff", "HEAD", "--name-only", "--", *pathspecs)
        if proc.returncode != 0:
            return []
        return [n for n in proc.stdout.decode().splitlines() if n]

    def walk(self, *roots: str, suffix: str) -> list[Path]:
        """Every file with `suffix` under `roots`, sorted, run-directory free."""
        found: list[Path] = []
        for top in roots:
            base = self.root / top
            if not base.is_dir():
                continue
            found.extend(p for p in base.rglob(f"*{suffix}") if p.is_file())
        return sorted(found)

    def rel(self, path: Path) -> str:
        try:
            return str(path.relative_to(self.root))
        except ValueError:
            return str(path)
