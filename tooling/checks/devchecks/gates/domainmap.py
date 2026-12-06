"""Guard: the domain table in modules/README.md must match the tree.

One domain = one directory under `modules/` with a `default.nix`, and the list
is derived from the tree (`flake/nixos.nix` `allDomains`). The README table is
the only hand-kept copy of that list, so it rots as soon as a domain is
renamed: this gate compares both directions — a domain with no row and a row
with no directory.
"""

from __future__ import annotations

import re
import sys

from ..repo import Repo

README = "modules/README.md"
HEADING = re.compile(r"## Domains\s*")
ROW = re.compile(r"^\| `([a-z0-9-]+)`")


def _documented(readme: str) -> list[str]:
    names: list[str] = []
    in_table = False
    for line in readme.splitlines():
        if HEADING.fullmatch(line):
            in_table = True
            continue
        if in_table and line.startswith("## "):
            break
        if in_table:
            match = ROW.match(line)
            if match:
                names.append(match.group(1))
    return sorted(names)


def _actual(repo: Repo) -> list[str]:
    domains = []
    for directory in sorted((repo.root / "modules").glob("*/")):
        if not directory.is_dir():
            continue
        if (directory / "default.nix").is_file():
            domains.append(directory.name)
    return sorted(domains)


def run(repo: Repo) -> int:
    if not (repo.root / README).is_file():
        print(f"Domain map guard: {README} is missing", file=sys.stderr)
        return 1

    documented = _documented(repo.text(README))
    actual = _actual(repo)

    failed = False
    for domain in actual:
        if domain not in documented:
            print(f"Domain without a README row: {domain}", file=sys.stderr)
            failed = True
    for domain in documented:
        if domain not in actual:
            print(
                f"README row without a domain directory: {domain}",
                file=sys.stderr,
            )
            failed = True

    if failed:
        print(f"Domain map guard: FAILED ({README})", file=sys.stderr)
        return 1

    print(f"Domain map guard: OK ({len(actual)} domains)")
    return 0
