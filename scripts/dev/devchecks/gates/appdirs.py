"""Guard: the nix-maid apps auto-import contract holds.

`modules/user/nix-maid/apps/default.nix` imports every sibling `.nix` file and
every sibling directory that carries its own `default.nix`. Directory import is
opt-in per subdirectory: data and plugin-bundle directories (dsh-*, assets,
presets) need no deny-list and cannot break evaluation with

    error: Path 'modules/user/nix-maid/apps/<name>/default.nix'
           does not exist in Git repository "/etc/nixos"

The guard pins that contract. It fails if `default.nix` stops using
`importDir`/`includeDirs` (a hand-rolled `builtins.readDir` filter imports every
entry) and if `lib/neg-helpers.nix` drops the default.nix existence check that
makes the skip safe. The directories currently skipped are listed so a module
that lost its `default.nix` does not disappear silently.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

from ..repo import Repo

APPS_DIR = "modules/user/nix-maid/apps"
HELPERS = "lib/neg-helpers.nix"

IMPORT_DIR = re.compile(r"neg\.importDir")
INCLUDE_DIRS = re.compile(r"includeDirs\s*=\s*true")
IS_MODULE_DIR = re.compile(r"isModuleDir")
DEFAULT_NIX_CHECK = re.compile(r"pathExists.*default\.nix")


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def run(
    repo: Repo,
    apps_dir: str | None = None,
    helpers: str | None = None,
) -> int:
    apps = Path(apps_dir) if apps_dir else repo.path(APPS_DIR)
    helper = Path(helpers) if helpers else repo.path(HELPERS)
    default_nix = apps / "default.nix"

    for path in (apps, default_nix, helper):
        if not path.exists():
            print(f"missing required path: {path}", file=sys.stderr)
            return 1

    # Flush before the findings below go to stderr: with both streams on one
    # file the hint must still read as "checking, then what failed".
    print("Checking nix-maid app auto-import contract...", flush=True)

    if not IMPORT_DIR.search(_read(default_nix)):
        print(
            f"FAIL: {default_nix} does not call neg.importDir.",
            file=sys.stderr,
        )
        print(
            "      A hand-rolled builtins.readDir filter imports every entry,"
            " so any",
            file=sys.stderr,
        )
        print(
            "      directory without default.nix breaks the next system"
            " evaluation.",
            file=sys.stderr,
        )
        return 1

    if not INCLUDE_DIRS.search(_read(default_nix)):
        print(
            f"FAIL: {default_nix} does not set includeDirs = true — sibling"
            " module",
            file=sys.stderr,
        )
        print(
            "      directories would stop being imported.",
            file=sys.stderr,
        )
        return 1

    # The automatic skip is only safe while importDir requires a default.nix
    # before treating a directory as a module.
    helper_text = _read(helper)
    if not IS_MODULE_DIR.search(helper_text) or not DEFAULT_NIX_CHECK.search(
        helper_text
    ):
        print(
            f"FAIL: {helper} no longer gates directory import on default.nix"
            " existence",
            file=sys.stderr,
        )
        print(
            "      (expected isModuleDir + builtins.pathExists"
            " .../default.nix).",
            file=sys.stderr,
        )
        return 1

    modules = 0
    skipped: list[str] = []
    for entry in sorted(apps.iterdir()):
        if not entry.is_dir():
            continue
        if (entry / "default.nix").is_file():
            modules += 1
        else:
            skipped.append(entry.name)

    print(
        "OK: importDir contract intact;"
        f" {modules} directory(ies) imported,"
        f" {len(skipped)} data directory(ies) skipped automatically"
    )
    if skipped:
        print(f"    skipped (no default.nix): {' '.join(skipped)}")
    return 0
