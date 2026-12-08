"""Guard: Nix anti-patterns that used to be open-coded greps in `just lint`.

Two kinds of rule live here. The line rules are a table (`RULES`): each one
names the env gate that enables it, the tree it scans, an ERE it flags, an
optional ERE that drops hits, where the hits go, and the explanation to print.
The structural rules are functions, because grep cannot see block nesting or a
package's sibling files.

The first violation wins: the rule's explanation and its hits are printed and
the gate exits 1, exactly like the shell version this replaces.
"""

from __future__ import annotations

import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterator

from ..repo import Repo

# `grep -R`'s file set, minus the directories that hold build output, editor
# state or a local nix dump. `result*` covers the out-link and its numbered
# generations.
SKIP_DIRS = {".direnv", ".agent", ".git", "node_modules"}
SKIP_FILES = {"checks.nix"}


@dataclass(frozen=True)
class Rule:
    name: str
    gate: str  # env var that must equal 1, or "" for always-on
    scope: str  # path under the repo root to scan
    pattern: str
    filter: str | None
    stream: str  # "out" | "err"
    message: str


RULES: tuple[Rule, ...] = (
    Rule(
        "with-pkgs-list",
        "",
        ".",
        r"with\s+pkgs;\s*\[",
        None,
        "out",
        "Found discouraged pattern: use explicit pkgs.* items instead of "
        "`with pkgs; [...]`",
    ),
    Rule(
        "target-pkgs-with-pkgs",
        "",
        ".",
        r"targetPkgs\s*=\s*pkgs:\s*with\s+pkgs",
        None,
        "out",
        "Found discouraged pattern in FHS targetPkgs: avoid `with pkgs`",
    ),
    Rule(
        "execstart-mkdir-touch-rm",
        "",
        "modules",
        r"Exec(Start|Stop)(Pre|Post)\s*=.*"
        r"(mkdir(\s+-p)?|install(\s+-d)?|touch|rm\s+-rf?)",
        None,
        "out",
        "Found ExecStartPre/ExecStart with mkdir/touch/rm. Declare managed "
        "files (force = true) or wrappers instead.",
    ),
    Rule(
        "with-pkgs-lib",
        "",
        ".",
        r"\bwith\s+pkgs\.lib\b",
        None,
        "out",
        "Found discouraged pattern: avoid 'with pkgs.lib'; use explicit "
        "pkgs.lib.*",
    ),
    Rule(
        "with-pkgs-namespace",
        "",
        ".",
        r"\bwith\s+pkgs\.[A-Za-z0-9_-]+",
        r"pkgs\.lib\b",
        "out",
        "Found discouraged pattern: avoid 'with pkgs.<ns>'; reference "
        "explicit pkgs.<ns>.<item>",
    ),
    Rule(
        "execstart-direct-pkgs-bin",
        "EXECSTART_GUARD",
        "modules",
        r'ExecStart\s*=\s*".*\$\{pkgs\.[^}]+\}/bin/',
        None,
        "out",
        "Found ExecStart using direct ${pkgs.*}/bin path. Prefer:\n"
        '  let exe = lib.getExe\' pkgs.<pkg> "<bin>"; in "${exe} …"',
    ),
    Rule(
        "execstart-missing-escape-shell-args",
        "ESCAPEARGS_GUARD",
        "modules",
        r'ExecStart\s*=\s*let[^;]+in\s+"\$\{exe\}\s',
        "escapeShellArgs",
        "err",
        "Found ExecStart pattern using ${exe} without lib.escapeShellArgs "
        "for args:",
    ),
    Rule(
        "with-lib",
        "",
        ".",
        r"\bwith\s+lib\b",
        None,
        "out",
        "Found discouraged pattern: drop the bare `with lib;` line and "
        "qualify every lib symbol with the `lib.` prefix",
    ),
)


def rule_names() -> list[str]:
    """Every rule this gate can report, in execution order."""
    return [rule.name for rule in RULES] + [
        "restart-preset",
        "restart-preset-system",
        "timer-constructor",
        "dsh-plugin-source-kind",
        "manifest-version",
    ]


def _nix_files(repo: Repo, scope: str) -> Iterator[Path]:
    base = repo.root / scope
    if not base.is_dir():
        return
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(
            d
            for d in dirnames
            if d not in SKIP_DIRS and not d.startswith("result")
        )
        for name in sorted(filenames):
            if not name.endswith(".nix") or name in SKIP_FILES:
                continue
            yield Path(dirpath) / name


def _scan(repo: Repo, rule: Rule) -> list[str]:
    hits: list[str] = []
    matcher = re.compile(rule.pattern)
    drop = re.compile(rule.filter) if rule.filter else None
    for path in _nix_files(repo, rule.scope):
        text = path.read_text(encoding="utf-8", errors="replace")
        for number, line in enumerate(text.splitlines(), start=1):
            if not matcher.search(line):
                continue
            hit = f"{repo.rel(path)}:{number}:{line}"
            if drop and drop.search(hit):
                continue
            hits.append(hit)
    return hits


def _restart_preset(repo: Repo, scope: str) -> list[str]:
    """A hand-rolled `Restart = "on-failure";` inside a systemd services block.

    The restart policy must come from the `restartOnFailure` preset of
    lib/systemd-user.nix (see modules/AGENTS.md). Grep cannot see block
    nesting, so this walks the braces. The user and system variants differ
    only in the option prefix and the message.
    """
    option = "systemd.user.services" if scope == "user" else "systemd.services"
    prefix = re.compile(option.replace(".", r"\."))
    restart = re.compile(r'^\s*Restart\s*=\s*"on-failure";')
    hits: list[str] = []
    for top in ("modules", "hosts"):
        for path in _nix_files(repo, top):
            text = path.read_text(encoding="utf-8", errors="replace")
            if not prefix.search(text):
                continue
            in_block = False
            depth = 0
            for number, line in enumerate(text.splitlines(), start=1):
                if option in line:
                    in_block = True
                if not in_block:
                    continue
                opens = line.count("{")
                closes = line.count("}")
                depth += opens - closes
                if restart.match(line):
                    hits.append(f"{repo.rel(path)}:{number}:{line}")
                if depth <= 0 and opens + closes > 0:
                    in_block = False
    return hits


def _timer_constructor(repo: Repo) -> list[str]:
    """A hand-rolled `systemd[.user].timers.<name> = ...` definition.

    Timers come from lib/systemd-user.nix (`mkTimer` for system units,
    `mkUserTimer` for user units) so the timer policy (Persistent,
    RandomizedDelaySec, AccuracySec) and the paired service stay in one place.
    A line that only toggles an upstream timer — `= false;`, `= true;`,
    `= lib.mkForce false;` — is not a definition and is left alone.
    """
    definition = re.compile(
        r"^\s*systemd(?:\.user)?\.timers\.[A-Za-z0-9\"_.-]+\s*=\s*"
        r"(?!\s*(?:false\b|true\b|lib\.mkForce\s+(?:false|true)\b))"
    )
    hits: list[str] = []
    for top in ("modules", "hosts"):
        for path in _nix_files(repo, top):
            text = path.read_text(encoding="utf-8", errors="replace")
            for number, line in enumerate(text.splitlines(), start=1):
                if definition.match(line):
                    hits.append(f"{repo.rel(path)}:{number}:{line}")
    return hits


def _dsh_plugin_source_kind(repo: Repo) -> list[str]:
    """V4 sessions require a producer-owned source kind.

    The retired `{ kind: 'plugin', plugin: <name> }` wrapper is refused by
    persistence ("format v4 message requires a producer-owned source kind"),
    which fails the turn that appended the message. Repo plugins write
    `{ kind: 'plugin:<name>' }` — the kind the V3->V4 migration assigns.
    """
    pattern = re.compile(r"source:\s*\{[^}]*kind:\s*['\"]plugin['\"]")
    hits: list[str] = []
    base = repo.root / "modules/user/nix-maid/apps"
    if not base.is_dir():
        return hits
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(
            d
            for d in dirnames
            if d not in SKIP_DIRS and not d.startswith("result")
        )
        for name in sorted(filenames):
            if not name.endswith(".js"):
                continue
            path = Path(dirpath) / name
            text = path.read_text(encoding="utf-8", errors="replace")
            for number, line in enumerate(text.splitlines(), start=1):
                if pattern.search(line):
                    hits.append(f"{repo.rel(path)}:{number}:{line}")
    return hits


def _manifest_version(repo: Repo) -> list[str]:
    """A Rust package must read its version from the manifest.

    `version = (lib.importTOML ./Cargo.toml).package.version;` — a literal next
    to a Cargo.toml is the drift that once shipped a 0.1.0 binary from a 0.2.0
    package attr. For a crate that is *not* in this repo there is no Cargo.toml
    beside the derivation, so the version is read out of the source input
    (`version = (lib.importTOML "${src}/Cargo.toml").package.version;`).
    """
    # Line-anchored: a literal version is an indented attribute line, so the
    # module-level `version = …` of a `let` block is out of scope, like
    # `grep -E` scoped it.
    literal = re.compile(r'^\s+version\s*=\s*"', re.MULTILINE)
    hits: list[str] = []
    overlays = repo.root / "overlays"
    if not overlays.is_dir():
        return hits
    for directory in sorted(p for p in overlays.iterdir() if p.is_dir()):
        if not (directory / "Cargo.toml").is_file():
            continue
        candidate = directory / "default.nix"
        if candidate.is_file() and literal.search(candidate.read_text()):
            hits.append(
                f"{repo.rel(candidate)}: literal version next to Cargo.toml"
            )
    for candidate in sorted(overlays.glob("*.nix")):
        text = candidate.read_text(encoding="utf-8", errors="replace")
        if "buildRustPackage" not in text:
            continue
        if literal.search(text):
            hits.append(
                f"{repo.rel(candidate)}: literal version in a packaged Rust "
                "crate — read it out of the source input"
            )
    return hits


def run(repo: Repo) -> int:
    for rule in RULES:
        if rule.gate and os.environ.get(rule.gate) != "1":
            continue
        hits = _scan(repo, rule)
        if not hits:
            continue
        stream = sys.stderr if rule.stream == "err" else sys.stdout
        print(rule.message, file=stream)
        print("\n".join(hits), file=stream)
        return 1

    for scope in ("user", "system"):
        hits = _restart_preset(repo, scope)
        if hits:
            option = (
                "systemd.user.services"
                if scope == "user"
                else "systemd.services"
            )
            print(
                f"Found a hand-rolled restart policy in {option}: use the "
                "`restartOnFailure` preset (lib/systemd-user.nix); keep the "
                "delay as a caller-side RestartSec.",
                file=sys.stderr,
            )
            print("\n".join(hits), file=sys.stderr)
            return 1

    checks = (
        (
            _timer_constructor,
            "Found a hand-rolled systemd timer: declare it with mkTimer "
            "(system units) or mkUserTimer (user units) from "
            "lib/systemd-user.nix, so Persistent, RandomizedDelaySec and the "
            "paired service policy stay in one place.",
        ),
        (
            _dsh_plugin_source_kind,
            "Found a retired dsh message source kind in a plugin: write "
            "{ kind: 'plugin:<name>' }; V4 persistence refuses the "
            "{ kind: 'plugin', plugin: <name> } wrapper.",
        ),
        (
            _manifest_version,
            "Found a hardcoded version in a Rust package: read the manifest "
            "instead — version = (lib.importTOML ./Cargo.toml).package.version; "
            "and for a crate that arrives as an input, version = "
            '(lib.importTOML "${src}/Cargo.toml").package.version;.',
        ),
    )
    for scan, message in checks:
        hits = scan(repo)
        if hits:
            print(message, file=sys.stderr)
            print("\n".join(hits), file=sys.stderr)
            return 1

    return 0
