"""Guard: a package reference in a list carries an inline comment.

The repo convention (AGENTS.md, "Nix style: `pkgs.*` lists") is
`pkgs.foo # what it is for`. A bare name says nothing about why it is
installed, so the next reader re-derives the reason from the package name or
removes something that looked unused. The scan covers `modules/`, keeps only
lines that begin with a package reference after indentation, and drops the
constructors that are not packages (`with pkgs`, `inherit`, `pkgs.lib`, ...).

The module is `annotated.py`, not `annotations.py`: the `gates` package starts
with `from __future__ import annotations`, which binds that name in the package
namespace, and `from devchecks.gates import annotations` would then hand back
the `__future__` feature instead of the module.
"""

from __future__ import annotations

import re

from ..repo import Repo

# A package reference: `pkgs.` or `inputs.` followed by a name.
PKG_PATTERN = re.compile(r"(pkgs|inputs)\.[a-zA-Z0-9_-]+")

# Non-package references and constructors: these are never annotated.
EXCLUDE_PATTERN = re.compile(
    r"(with pkgs"
    r"|inherit"
    r"|pkgs\.lib"
    r"|pkgs\.stdenv"
    r"|pkgs\.system"
    r"|pkgs\.config"
    r"|pkgs\.callPackage"
    r"|pkgs\.write"
    r"|pkgs\.fetch"
    r"|pkgs\.python"
    r"|pkgs\.build"
    r"|pkgs\.runCommand"
    r"|pkgs\.symlinkJoin"
    r"|pkgs\.replaceVars"
    r"|pkgs\.override"
    r"|pkgs\.neg\s*="
    r"|pkgs\.recurseIntoAttrs"
    r"|pkgs\.linuxPackages)"
)

# A `grep -n` style match line whose text starts with a package reference.
# The leading `modules/.*:` mirror is what keeps mid-line references (an
# argument to a helper, a `let` binding) out of the report.
UNANNOTATED = re.compile(r"^modules/.*:[0-9]+:\s*(pkgs|inputs)\.")


def _hits(repo: Repo) -> list[str]:
    """`path:line:text` of every unannotated package reference, sorted."""
    hits: list[str] = []
    base = repo.path("modules")
    if not base.is_dir():
        return hits
    for path in sorted(base.rglob("*")):
        # A symlink met during the walk is not followed by the bash original.
        if path.is_symlink() or not path.is_file():
            continue
        raw = path.read_bytes()
        # A file with a NUL byte is binary: the original reports no line for it.
        if b"\0" in raw:
            continue
        rel = repo.rel(path)
        for number, line in enumerate(
            raw.decode("utf-8", "replace").splitlines(), start=1
        ):
            if not PKG_PATTERN.search(line):
                continue
            # The remaining filters see the whole `path:line:text` record.
            hit = f"{rel}:{number}:{line}"
            # A comment anywhere earns the line an exemption.
            if "#" in hit:
                continue
            if EXCLUDE_PATTERN.search(hit):
                continue
            if UNANNOTATED.search(hit):
                hits.append(hit)
    return hits


def run(repo: Repo) -> int:
    print("Checking for unannotated package references in modules/...")

    hits = _hits(repo)
    if hits:
        print("Error: Found unannotated package references:")
        print("-" * 80)
        for hit in hits:
            print(hit)
        print("-" * 80)
        print("")
        print("Please add a short inline comment to each package, e.g.:")
        print("  pkgs.hello # a friendly greeting tool")
        return 1

    print("All package references appear to have annotations. Good job!")
    return 0
