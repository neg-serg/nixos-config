"""Guard: Markdown is English-only — no Cyrillic, no CJK.

Policy (hard rule, see AGENTS.md): documentation is English-only, and there are
no `*.ru.md` variants either. Three files are allowlisted because they carry
glyphs as *content examples* (keyboard-layout tables, a UTF-8 test corpus);
prose in them is still English.
"""

from __future__ import annotations

import os
import re
import sys

from ..repo import Repo

CYRILLIC = "[\u0400-\u04ff]"
CJK = "[\u4e00-\u9fff]"
GLYPH_ALLOWLIST = {
    "docs/howto/hotkeys-ru-layout.md",
    "docs/howto/swayimg-hotkeys.md",
    ".agent/upstream-fix/verification.md",
}


def _hits(text: str, pattern: str) -> list[tuple[int, str]]:
    matcher = re.compile(pattern)
    return [
        (number, line)
        for number, line in enumerate(text.splitlines(), start=1)
        if matcher.search(line)
    ]


def run(repo: Repo) -> int:
    if os.environ.get("SKIP_MARKDOWN_CHECK") == "1":
        return 0

    if not repo.is_git():
        print(
            "Markdown language policy: not a git work tree, skipping",
            file=sys.stderr,
        )
        return 0

    failed = False
    for markdown in repo.tracked("--", "*.md"):
        if markdown in GLYPH_ALLOWLIST:
            continue
        path = repo.root / markdown
        if path.is_symlink():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        hits = _hits(text, CYRILLIC)
        if not hits:
            hits = _hits(text, CJK)
            if not hits:
                continue
            kind = "Chinese"
        else:
            kind = "Cyrillic"
        print(
            f"Markdown language policy violation: {kind} found in {markdown}",
            file=sys.stderr,
        )
        for number, line in hits[:5]:
            print(f"{number}:{line}", file=sys.stderr)
        failed = True

    if failed:
        print(
            "Markdown language policy: FAILED (English-only docs;"
            " no Cyrillic/CJK in *.md)",
            file=sys.stderr,
        )
        return 1

    print("Markdown language policy: OK")
    return 0
