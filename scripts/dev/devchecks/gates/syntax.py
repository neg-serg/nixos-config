"""Gate: parse every non-Nix, non-Python file in the tree.

Why: `just fmt` and the flake checks see Nix and Python only. The rest of the
tree — Lua/Luau scene logic, JavaScript host halves, JSON/JSONC data, TOML,
CSS and the shell corpus — is edited by hand and would otherwise fail at load
time on a running system. The `*.luau` case cost a real incident: a `...`
inside a closure took the panels scene down with no handlers at all while
every gate stayed green.

Every section discovers its files through `git ls-files` (dropping ones
deleted in the working tree), warns and skips when its parser is not
installed, and keeps going after a failure so one run reports every broken
file. This is a port of `scripts/dev/check-all-syntax.sh`; the section list,
the report lines and the exit status are unchanged.
"""

from __future__ import annotations

import concurrent.futures
import importlib
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Sequence

from ..repo import Repo

# More diagnostic lines than this is noise: the first ones name the file, the
# line and the column already.
DIAGNOSTIC_LINES = 5
# Used when PMAP_JOBS is unset or bogus, like the bash pmap did.
DEFAULT_JOBS = 4

# QML JavaScript modules start with `.pragma library`, a Qt directive node
# does not parse. Only lines anchored at column 0 are stripped, as before.
PRAGMA = re.compile(r"^\.pragma")
# An ESM file fails a plain CommonJS stdin parse; the check switches to
# --input-type=module when a top-level import/export is present.
ESM = re.compile(r"^(?:import|export)\s", re.MULTILINE)
# JSONC comment stripping is line-anchored on purpose: a `//` inside a string
# (a URL) or a trailing comment must survive so jq still sees valid JSON.
JSONC_LINE = re.compile(r"^\s*//")
JSONC_BLOCK_START = re.compile(r"^\s*/\*")
JSONC_BLOCK_END = re.compile(r"^\s*\*/")
# The shell corpus is selected by this shebang pattern, not by a suffix: the
# tree has extensionless launchers and wrappers. `[^A-Za-z0-9_]` keeps
# `#!/bin/shellcheck` and `#!/bin/sh5` out of the corpus.
SHEBANG = re.compile(
    r"^#!\s*/(?:usr/)?bin/(?:env\s+)?(?:ba)?sh(?:[^A-Za-z0-9_]|$)"
)

# A checker returns (ok, diagnostics) for one repo-relative path.
Checker = Callable[[Repo, str], "tuple[bool, str]"]


def _capture(
    argv: Sequence[str],
    *,
    cwd: Path | None = None,
    stdin: bytes | None = None,
    discard_stdout: bool = False,
) -> tuple[bool, str]:
    """Run one parser and return (ok, diagnostics).

    With `discard_stdout` the program's stdout is dropped and stderr kept —
    the bash wrapper `{ cmd > /dev/null; } 2>&1` for the checkers whose stdout
    is a listing on success. Otherwise stderr is merged into stdout at the fd
    level, which is the `cmd 2>&1` merge the original used.
    """
    proc = subprocess.run(
        argv,
        cwd=cwd,
        input=stdin,
        stdout=subprocess.DEVNULL if discard_stdout else subprocess.PIPE,
        stderr=subprocess.PIPE if discard_stdout else subprocess.STDOUT,
        check=False,
    )
    captured = (proc.stderr if discard_stdout else proc.stdout) or b""
    return proc.returncode == 0, captured.decode("utf-8", "replace")


def _check_lua(repo: Repo, rel: str) -> tuple[bool, str]:
    # luajit -b compiles to bytecode without executing it; -l lists the
    # result on stdout, which is discarded. Syntax errors go to stderr.
    return _capture(["luajit", "-bl", rel], cwd=repo.root, discard_stdout=True)


def _check_js(repo: Repo, rel: str) -> tuple[bool, str]:
    text = repo.text(rel)
    input_type = "module" if ESM.search(text) else "commonjs"
    stripped = "".join(
        f"{line}\n" for line in text.splitlines() if not PRAGMA.match(line)
    )
    return _capture(
        ["node", f"--input-type={input_type}", "--check", "-"],
        cwd=repo.root,
        stdin=stripped.encode(),
    )


def _check_json(repo: Repo, rel: str) -> tuple[bool, str]:
    return _capture(["jq", ".", rel], cwd=repo.root, discard_stdout=True)


def _strip_jsonc(text: str) -> str:
    """Drop whole-line `//` comments and line-anchored `/* ... */` blocks."""
    kept: list[str] = []
    in_block = False
    for line in text.splitlines():
        if in_block:
            if JSONC_BLOCK_END.match(line):
                in_block = False
            continue
        if JSONC_LINE.match(line):
            continue
        if JSONC_BLOCK_START.match(line):
            in_block = True
            continue
        kept.append(line)
    return "".join(f"{line}\n" for line in kept)


def _check_jsonc(repo: Repo, rel: str) -> tuple[bool, str]:
    return _capture(
        ["jq", "."],
        cwd=repo.root,
        stdin=_strip_jsonc(repo.text(rel)).encode(),
        discard_stdout=True,
    )


def _toml_parser():
    """The TOML reader: stdlib `tomllib`, `tomli` only on Python 3.10."""
    for name in ("tomllib", "tomli"):
        try:
            return importlib.import_module(name)
        except ImportError:
            continue
    return None


def _check_toml(repo: Repo, rel: str) -> tuple[bool, str]:
    parser = _toml_parser()
    try:
        with (repo.root / rel).open("rb") as handle:
            parser.load(handle)
    except Exception as exc:  # any parse failure is the diagnostic
        return False, str(exc)
    return True, ""


def _check_css(repo: Repo, rel: str) -> tuple[bool, str]:
    # No devshell tool parses CSS; brace balance is what a broken edit breaks
    # first and it needs no dependency.
    text = repo.text(rel)
    opens = text.count("{")
    closes = text.count("}")
    if opens != closes:
        return False, f"Unbalanced braces: {opens} open vs {closes} close"
    return True, ""


def _check_osh(repo: Repo, rel: str) -> tuple[bool, str]:
    # The bash-compatible parser from Oils. It catches syntax-level bashisms
    # that the runtime would only hit later; runtime-only incompatibilities
    # are out of scope for -n.
    return _capture(["osh", "-n", rel], cwd=repo.root)


@dataclass(frozen=True)
class Section:
    """One row of the section table: which files, checked how."""

    header: str
    tool: str
    warning: str
    label: str
    globs: tuple[str, ...]
    check: Checker
    batch: bool = False


# Order is the report order; the shell corpus follows this table.
SECTIONS: tuple[Section, ...] = (
    Section(
        header="Lua syntax",
        tool="luajit",
        warning="luajit not found; skipping Lua syntax check",
        label="Lua",
        globs=("*.lua", "*.luau"),
        check=_check_lua,
    ),
    Section(
        header="JavaScript syntax",
        tool="node",
        warning="node not found; skipping JavaScript syntax check",
        label="JavaScript",
        globs=("*.js",),
        check=_check_js,
    ),
    Section(
        header="JSON syntax",
        tool="jq",
        warning="jq not found; skipping JSON syntax check",
        label="JSON",
        globs=("*.json",),
        check=_check_json,
    ),
    Section(
        header="JSONC syntax",
        tool="jq",
        warning="jq not found; skipping JSONC syntax check",
        label="JSONC",
        globs=("*.jsonc",),
        check=_check_jsonc,
    ),
    Section(
        header="TOML syntax",
        tool="python3",
        warning="python3 not found; skipping TOML syntax check",
        label="TOML",
        globs=("*.toml",),
        check=_check_toml,
        batch=True,
    ),
    Section(
        header="CSS brace balance",
        tool="python3",
        warning="python3 not found; skipping CSS brace check",
        label="CSS",
        globs=("*.css",),
        check=_check_css,
        batch=True,
    ),
)


def _skip_warning(section: Section) -> str | None:
    """The warning to print when a section cannot run, else None.

    A missing tool skips its section without failing: the gate must stay
    usable in a checkout where a parser is not installed. The TOML reader can
    also be absent on Python 3.10 without `tomli`; that is reported instead of
    crashing the whole gate.
    """
    if shutil.which(section.tool) is None:
        return section.warning
    if section.check is _check_toml and _toml_parser() is None:
        return "tomllib not found; skipping TOML syntax check"
    return None


def _jobs() -> int:
    """Worker count: PMAP_JOBS, else the core count, else a small floor."""
    raw = os.environ.get("PMAP_JOBS", "")
    try:
        jobs = int(raw)
    except ValueError:
        jobs = 0
    return jobs if jobs >= 1 else os.cpu_count() or DEFAULT_JOBS


def _report(rel: str, output: str) -> None:
    """Print one failure: the path, up to five diagnostics, a blank line."""
    print(f"ERROR: {rel}")
    for line in output.splitlines()[:DIAGNOSTIC_LINES] or [""]:
        print(line)
    print()


def _each(repo: Repo, files: Sequence[str], check: Checker) -> bool:
    """Check every file, replay diagnostics in input order; return ok."""
    jobs = min(_jobs(), len(files)) or 1
    if jobs == 1:
        results = [(rel, check(repo, rel)) for rel in files]
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
            results = list(
                pool.map(lambda rel: (rel, check(repo, rel)), files)
            )
    failed = False
    for rel, (ok, output) in results:
        if not ok:
            _report(rel, output)
            failed = True
    return not failed


def _batch(repo: Repo, files: Sequence[str], check: Checker) -> bool:
    """Check a whole section in process: no parser start per file."""
    failed = False
    for rel in files:
        ok, output = check(repo, rel)
        if not ok:
            _report(rel, output)
            failed = True
    return not failed


def _shell_corpus(repo: Repo) -> list[str]:
    """Tracked files whose first line is a shell shebang."""
    found: list[str] = []
    for rel in repo.tracked("--", "."):
        try:
            with (repo.root / rel).open(
                encoding="utf-8", errors="replace"
            ) as handle:
                first = handle.readline()
        except OSError:
            continue
        if SHEBANG.match(first):
            found.append(rel)
    return found


def run(repo: Repo) -> int:
    failed = False

    for section in SECTIONS:
        print(f"Checking {section.header}...")
        warning = _skip_warning(section)
        if warning is not None:
            print(f"WARNING: {warning}", file=sys.stderr)
            continue
        files = repo.tracked("--", *section.globs)
        if files:
            worker = _batch if section.batch else _each
            if not worker(repo, files, section.check):
                failed = True
        print(f"Checked {len(files)} {section.label} file(s)")

    # The shell corpus is selected by shebang, not by glob: a `.sh` file
    # without one is not shell, and an extensionless launcher is.
    if shutil.which("osh") is None:
        print(
            "WARNING: osh not found; skipping shell syntax check",
            file=sys.stderr,
        )
    else:
        print("Checking Shell syntax (osh)...")
        shells = _shell_corpus(repo)
        if shells and not _each(repo, shells, _check_osh):
            failed = True
        print(f"Checked {len(shells)} shell script(s) with osh -n")

    print()
    if failed:
        print("FAILED: syntax errors found (see above)")
        return 1
    print("All syntax checks passed!")
    return 0
