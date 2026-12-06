"""Command line entry point: `python3 -m devchecks <gate> [--root PATH]`."""

from __future__ import annotations

import argparse
import sys

from .gates import GATES
from .repo import Repo


def main(argv: list[str] | None = None) -> int:
    # A gate mixes a stdout report ("Checking Lua syntax...") with stderr
    # diagnostics. When both go down one pipe — the lint driver captures
    # `2>&1` into a single log — Python's block buffering would push every
    # stdout line behind the errors, unlike the shell gates this replaces.
    # Line buffering restores the merged order. Not every stream object can be
    # reconfigured (pytest's capture fixture cannot), hence the guard.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(line_buffering=True)

    parser = argparse.ArgumentParser(
        prog="devchecks",
        description="Repository gates for /etc/nixos.",
    )
    parser.add_argument(
        "gate",
        nargs="?",
        help="gate to run; --list prints the names",
    )
    parser.add_argument(
        "--root",
        metavar="PATH",
        default=None,
        help="checkout to run against (default: the git top level, else cwd)",
    )
    parser.add_argument(
        "--list",
        nargs="?",
        const="",
        metavar="GATE",
        help="print the gate names (or, with GATE, that gate's rules)"
        " and exit",
    )
    args = parser.parse_args(argv)

    if args.list is not None:
        if not args.list:
            for name in sorted(GATES):
                print(name)
            return 0
        run = GATES.get(args.list)
        if run is None:
            print(f"devchecks: unknown gate {args.list!r}", file=sys.stderr)
            return 2
        import importlib

        module = importlib.import_module(run.__module__)
        names = getattr(module, "rule_names", None)
        if names is None:
            print(f"devchecks: gate {args.list!r} has no rule list")
            return 0
        for name in names():
            print(name)
        return 0

    if not args.gate:
        parser.error("a gate name is required (--list shows them)")

    run = GATES.get(args.gate)
    if run is None:
        print(
            f"devchecks: unknown gate {args.gate!r} (see --list)",
            file=sys.stderr,
        )
        return 2

    return run(Repo.resolve(args.root))
