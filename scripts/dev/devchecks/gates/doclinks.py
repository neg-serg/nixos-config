"""Guard: relative links in tracked Markdown must resolve.

`docs/` was removed while README.md and AGENTS.md kept pointing into it. A link
to a missing file is indistinguishable from a deliberate one until someone
clicks it, so every `](target)` that is not http(s)/mailto/anchor-only is
resolved against the file's directory and a miss fails the check.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

from ..repo import Repo

# `](` then everything up to the closing parenthesis. Anchors are stripped
# later: only the path part is resolved.
LINK = re.compile(r"\]\(([^)]+)")
# Schemes and anchors need no resolution; templated/pseudo links cannot be.
SKIP_PREFIX = ("http://", "https://", "mailto:", "<", "#")
SKIP_ANY = ("<", "*", "$", "{")


def _targets(text: str) -> list[str]:
    return [match.group(1) for match in LINK.finditer(text)]


def _check(repo: Repo, markdown: str, target: str) -> bool | None:
    """Resolve one link: True = resolves, False = broken, None = not checked."""
    path = target.split("#", 1)[0]
    if not path:
        return None
    if path.startswith(SKIP_PREFIX) or any(ch in path for ch in SKIP_ANY):
        return None
    if path.startswith("/"):
        resolved = repo.root / path.lstrip("/")
    else:
        resolved = Path(markdown).parent / path
    return (repo.root / resolved).exists()


def run(repo: Repo) -> int:
    broken: list[str] = []
    checked = 0

    for markdown in repo.tracked("--", "*.md"):
        for target in _targets(repo.text(markdown)):
            result = _check(repo, markdown, target)
            if result is None:
                continue
            checked += 1
            if not result:
                broken.append(f"Broken markdown link: {markdown} -> {target}")

    if broken:
        for line in broken:
            print(line, file=sys.stderr)
        print("Markdown link guard: FAILED", file=sys.stderr)
        return 1

    # A guard that resolves nothing is not a guard: an extraction regression
    # once reported "OK (0 relative links)" for months. Fail loudly instead.
    if checked == 0:
        print(
            "Markdown link guard: FAILED (found no relative links to check;"
            " is the extraction broken?)",
            file=sys.stderr,
        )
        return 1

    print(f"Markdown link guard: OK ({checked} relative links)")
    return 0
