"""Guard: two path rules over the Nix module trees.

Rule 1 — no repo-root references written as `../..` chains in `modules/`,
`hosts/` or `overlays/`. A counted-up path is a path that drifts: move the
file, or wrap it in one more directory, and the reference silently points
elsewhere until an evaluation fails far from the edit. The supported ways to
reach the repo root are `config.lib.neg.path` / `readFile` / `files.<…>` in a
config body, `neg.rooted repoRoot` in a top-level `let`, and `paths` (or
`neg.functions.pkg "name"`) in a package file. `./sibling.nix` stays fine: it
cannot drift. `flake/`, `lib/` and `tests/` are not scanned — that is where
repo-relative references are inherent.

Rule 2 — no absolute `/home/<user>` path in `modules/`, `hosts/` or `lib/`. A
literal `$HOME` makes the tree host-specific: a renamed user or a second host
silently points at the old home. Modules use `config.lib.neg.homeDir` (derived
from `users.main`); `lib/` helpers take `homeDir` as an argument. `flake.nix`
(a machine-local path input) and `overlays/` (no config in a package function)
are out of scope on purpose.

Both rules run even when one fails: the report must carry every violation.
"""

from __future__ import annotations

import re
import sys

from ..repo import Repo

# Rule 1 scans these; rule 2 scans the first three plus `lib/`.
RELATIVE_DIRS = ("modules", "hosts", "overlays")
HOME_DIRS = ("modules", "hosts", "lib")

RELATIVE_MARKER = "allow-relative:"
RELATIVE_FILE_MARKER = "allow-relative-file:"
HOME_MARKER = "allow-absolute-home"

# Comment text is stripped before matching: a `#` inside a string is not
# understood, which is documented — such a line can hide its tail, so markers
# stay explicit.
COMMENT = re.compile(r"#.*")
# `/home/<user>` not preceded by a path-ish character, so `/srv/home/neg` and
# `foo/home/neg` do not match while a quoted or space-separated path does.
HOME_PATH = re.compile(r"(?:^|[^A-Za-z0-9._/-])/home/[A-Za-z0-9._-]+")

RELATIVE_HINT = (
    "Use config.lib.neg.path/readFile/files in a config body,",
    "neg.rooted repoRoot in a top-level let, or in a package",
    'neg.functions.pkg "name" / paths.path (see lib/README.md →',
    "Which resolver, where), or",
    "mark the line '# allow-relative: <reason>' on itself or the line",
    "before it if it truly must go up.",
)


def _lines(text: str) -> list[str]:
    """Split into lines the way awk counts records (`\\n` only, no phantom)."""
    if not text.endswith("\n"):
        return text.split("\n") if text else []
    return text.split("\n")[:-1]


def _nix_files(repo: Repo, roots: tuple[str, ...]) -> list[str]:
    """Repo-relative `*.nix` paths under `roots`, sorted like `sort` did.

    This is rule 1's order (`find … | sort`): one global sort. `Repo.walk`
    sorts `Path` objects, which compares per path component, so the relative
    names are re-sorted as whole strings.
    """
    return sorted(repo.rel(path) for path in repo.walk(*roots, suffix=".nix"))


def _nix_files_by_root(repo: Repo, roots: tuple[str, ...]) -> list[str]:
    """Rule 2's order: `find` visited its arguments one root at a time."""
    found: list[str] = []
    for top in roots:
        found.extend(
            sorted(repo.rel(path) for path in repo.walk(top, suffix=".nix"))
        )
    return found


def _check_relative(repo: Repo) -> bool:
    for name in RELATIVE_DIRS:
        if not (repo.root / name).is_dir():
            print(
                f"missing required directory: {repo.root / name}",
                file=sys.stderr,
            )
            return False

    print("Checking for repo-root references written as ../.. chains...")

    files = _nix_files(repo, RELATIVE_DIRS)
    # `printf '%s\n' "" | wc -l` counts one record even for an empty list;
    # the number in the report stays the number the shell printed.
    scanned = max(len(files), 1)

    exempt = [
        name for name in files if RELATIVE_FILE_MARKER in repo.text(name)
    ]
    opt_out = set(exempt)

    found: list[str] = []
    for name in files:
        if name in opt_out:
            continue
        prev = ""  # a marker never leaks across files
        for number, raw in enumerate(_lines(repo.text(name)), start=1):
            code = COMMENT.sub("", raw)
            allowed = RELATIVE_MARKER in raw or RELATIVE_MARKER in prev
            if "../" in code and not allowed:
                found.append(f"{name}:{number}: {raw}")
            prev = raw
    found.sort()

    if found:
        print(
            f"FAIL: {scanned} files scanned, repo-root references found:",
            file=sys.stderr,
        )
        for line in found:
            print(line, file=sys.stderr)
        print(file=sys.stderr)
        for line in RELATIVE_HINT:
            print(line, file=sys.stderr)
        return False

    # The exemption stays visible: a file that opted out is listed, not hidden.
    for name in exempt:
        print(f"  exempt (allow-relative-file): {name}")
    print(
        f"OK: no repo-root references as ../.. chains ({scanned} files scanned)"
    )
    return True


def _check_absolute_home(repo: Repo) -> bool:
    # `find modules hosts lib` exits nonzero when one of its arguments is
    # missing, and `pipefail` turned that into a failure with an otherwise
    # empty report. A partial checkout keeps failing, like it did there.
    failed = not all((repo.root / top).is_dir() for top in HOME_DIRS)

    for name in _nix_files_by_root(repo, HOME_DIRS):
        hits: list[str] = []
        prev = ""
        prev2 = ""
        for number, raw in enumerate(_lines(repo.text(name)), start=1):
            code = COMMENT.sub("", raw)
            if (
                HOME_PATH.search(code)
                and HOME_MARKER not in raw
                and HOME_MARKER not in prev
                and HOME_MARKER not in prev2
            ):
                hits.append(f"{number}:{raw}")
            prev2, prev = prev, raw
        if hits:
            print(f"{name}:", file=sys.stderr)
            for hit in hits:
                print(hit, file=sys.stderr)
            failed = True

    if failed:
        print(
            "Absolute home path guard: FAILED"
            " (use config.lib.neg.homeDir or pass homeDir)",
            file=sys.stderr,
        )
        return False
    print("Absolute home path guard: OK")
    return True


def run(repo: Repo) -> int:
    relative = _check_relative(repo)
    absolute = _check_absolute_home(repo)
    return 0 if relative and absolute else 1
