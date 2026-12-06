"""Guard: the zsh syntax theme and LS_COLORS agree, and both stay on-palette.

Two files paint the same shell: `files/shell/dircolors/dircolors` is what `ls`
and zsh completion use, `files/shell/zsh-native-syntax/neg.ini` is the
zsh-native-syntax theme. The engine overlays the INI on LS_COLORS for
extensions, and `ls` only ever sees LS_COLORS, so the same extension has to
resolve to the same colour in both files — before this guard the two tables
had drifted, and a file was one colour in the listing and another at the
prompt. Where an extension appears twice (both files carry historical
duplicates), the last entry wins, which is also what the engine's map and
LS_COLORS matching do.

Rules:
  1. every extension present in both files maps to the same foreground hex;
  2. every colour in both files is one of the palette stops below — the
     palette is the point of the theme, an ad-hoc hex is how it drifts;
  3. no 256-colour index survives (38;5;N / 48;5;N in dircolors, a bare
     number as a colour in the INI): an index is whatever the terminal says
     it is, which is exactly what the 24-bit rewrite removed.
  4. the dircolors file still parses in the real implementations. Only
     `*pattern`, `.ext` and keywords (TERM/COLOR/EIGHTBIT/OPTIONS, the type
     names) are valid first tokens; a bare `bashrc` or `@.service` is not.
     GNU's parser drops such a line silently, but uutils' — the `dircolors`
     on PATH since coreutils moved to uutils — aborts the whole file with
     "unrecognized keyword" and prints nothing, so `eval $(dircolors …)`
     leaves LS_COLORS empty and every fresh shell (a new kitty window) falls
     back to the built-in colours. That is the failure this guard missed when
     it re-implemented the parser in awk.

`DIRCOLORS_PARSERS` is a colon-separated list of parsers to run (default:
`dircolors` from PATH); the flake check passes both GNU and uutils.
`DIRCOLORS_PARSERS_REQUIRED=1` makes a missing parser a failure instead of a
local skip, so the gate cannot quietly degrade to nothing.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys

from ..repo import Repo

DIRCOLORS = "files/shell/dircolors/dircolors"
THEME = "files/shell/zsh-native-syntax/neg.ini"
SOURCES = (THEME, DIRCOLORS)

# The palette is neg.nvim's (lua/neg/palette.lua) plus the two CIELAB-derived
# stops and the two 25% tints the theme needs. Extend the list together with
# the theme, so the guard records the decision.
PALETTE = frozenset("""
    #363f4b #506a7d #6c7e96 #6e879f #7387a1 #a5c1e6 #d1e5ff
    #395573 #005f87 #2b7694 #005faf #367cb0 #4779b3 #6289b3 #7095b0
    #127978 #148787 #357b63 #127a57 #007a66
    #1d4aaf #746b9e #a47ead #c8a8ef #6b0f2a #5f0000 #cf4f88
    #15181f #0c1c30 #1c334e #223f73 #272727 #000000 #001f1a #1b040b
    """.split())

FILE_EXTENSIONS = "[file-extensions]"
COMMENT_LINE = re.compile(r"^[ \t]*[;#]")
INLINE_COMMENT = re.compile(r";.*")
KEY = re.compile(r"[ \t]*=.*")
VALUE = re.compile(r"^[^=]*=")
BLANKS = re.compile(r"[ \t]")
NON_COLOUR = frozenset(
    ("", "none", "bold", "italic", "underline", "standout", "strikethrough")
)

HEX = re.compile(r"#[0-9a-fA-F]{6}")
SGR_24BIT = re.compile(r"(?:38|48);2;(?:[0-9]{1,3};){2}[0-9]{1,3}")
INDEX_256 = re.compile(r"(?:38|48);5;[0-9]+")
INDEX_THEME = re.compile(r"^(?:bg:)?[0-9]+$")
LS_COLORS_LINE = re.compile(r"^LS_COLORS='(.*)';$", re.MULTILINE)
# A valid dircolors first token: a pattern (`*`/`.`) or a keyword (ALL_CAPS).
PATTERN = re.compile(r"^[*.]")
KEYWORD = re.compile(r"^[A-Z][A-Z_]*$")
SKIP_LINE = re.compile(r"^[ \t]*(?:#|$)")


def _lines(text: str) -> list[str]:
    """Split into lines the way awk counts records (`\\n` only, no phantom)."""
    if not text.endswith("\n"):
        return text.split("\n") if text else []
    return text.split("\n")[:-1]


def _byte(value: str) -> int:
    """Augmented awk arithmetic: a non-number contributes 0."""
    try:
        return int(value, 10)
    except ValueError:
        return 0


def _foreground(fields: str) -> str:
    """First colour part of a comma-separated INI value, lowercased."""
    for part in fields.split(","):
        if part in NON_COLOUR or part.startswith("bg:"):
            continue
        return part.lower()
    return ""


def _theme_extensions(text: str) -> dict[str, str]:
    """`ext -> foreground hex` from `[file-extensions]`, last entry wins."""
    table: dict[str, str] = {}
    section = ""
    for line in _lines(text):
        if line.startswith("["):
            section = line
            continue
        if section != FILE_EXTENSIONS or COMMENT_LINE.match(line):
            continue
        key = KEY.sub("", line)
        if not key:
            continue
        value = INLINE_COMMENT.sub("", VALUE.sub("", line))
        foreground = _foreground(BLANKS.sub("", value))
        if foreground:
            table[key] = foreground
    return table


def _dircolors_extensions(text: str) -> dict[str, str]:
    """`ext -> foreground hex` from `.ext` lines, last entry wins."""
    table: dict[str, str] = {}
    for line in _lines(text):
        if not line.startswith("."):
            continue
        fields = line.split()
        if len(fields) < 2:
            continue
        parts = fields[1].split(";")
        foreground = ""
        # 38;2;r;g;b needs five fields; a later sequence in the same field
        # wins, exactly like the awk scan this replaces.
        for index in range(len(parts) - 4):
            if parts[index] == "38" and parts[index + 1] == "2":
                red, green, blue = parts[index + 2 : index + 5]
                foreground = (
                    f"#{_byte(red):02x}{_byte(green):02x}{_byte(blue):02x}"
                )
        if foreground:
            table[fields[0][1:]] = foreground.lower()
    return table


def _used_colours(
    theme: str,
    dircolors: str,
    theme_ext: dict[str, str],
    dircolors_ext: dict[str, str],
) -> set[str]:
    """Every colour either file actually paints with, lowercased."""
    used: set[str] = set(theme_ext.values()) | set(dircolors_ext.values())
    for text in (theme, dircolors):
        for line in _lines(text):
            if COMMENT_LINE.match(line):
                continue
            used.update(found.lower() for found in HEX.findall(line))
    for match in SGR_24BIT.finditer(dircolors):
        red, green, blue = match.group(0).split(";")[2:5]
        used.add(f"#{_byte(red):02x}{_byte(green):02x}{_byte(blue):02x}")
    return used


def _report_mismatches(
    theme_ext: dict[str, str], dircolors_ext: dict[str, str]
) -> bool:
    """Rule 1: one extension, one colour. True when anything disagrees."""
    lines: list[str] = []
    for name in sorted(set(theme_ext) & set(dircolors_ext)):
        if theme_ext[name] == dircolors_ext[name]:
            continue
        lines.append(
            "  %-18s theme %s  dircolors %s"
            % (name, theme_ext[name], dircolors_ext[name])
        )
    if not lines:
        return False
    for line in lines:
        print(line, file=sys.stderr)
    print(
        f"Shell palette: extension colours disagree between {THEME}"
        f" and {DIRCOLORS}",
        file=sys.stderr,
    )
    return True


def _report_off_palette(used: set[str]) -> bool:
    """Rule 2: every painted colour is a palette stop."""
    off = sorted(used - PALETTE)
    if not off:
        return False
    print("Shell palette: colours outside the palette:", file=sys.stderr)
    for colour in off:
        print(f"  {colour}", file=sys.stderr)
    return True


def _report_dircolors_indexes(lines: list[str]) -> bool:
    """Rule 3a: no 256-colour index in the LS_COLORS file."""
    hits = [
        (number, line)
        for number, line in enumerate(lines, 1)
        if INDEX_256.search(line)
    ]
    if not hits:
        return False
    print(
        f"Shell palette: 256-colour indexes left in {DIRCOLORS}:",
        file=sys.stderr,
    )
    for number, line in hits[:8]:
        print(f"  {number}:{line}", file=sys.stderr)
    print(f"  … {len(hits)} lines in total", file=sys.stderr)
    return True


def _report_theme_indexes(lines: list[str]) -> bool:
    """Rule 3b: no bare colour index in the INI `[file-extensions]` table."""
    hits: list[str] = []
    section = ""
    for number, line in enumerate(lines, 1):
        if line.startswith("["):
            section = line
            continue
        if section != FILE_EXTENSIONS or COMMENT_LINE.match(line):
            continue
        value = INLINE_COMMENT.sub("", VALUE.sub("", line))
        for part in BLANKS.sub("", value).split(","):
            if INDEX_THEME.match(part):
                hits.append(f"  {number}: {line}")
    if not hits:
        return False
    for hit in hits[:8]:
        print(hit, file=sys.stderr)
    print(f"Shell palette: colour indexes left in {THEME}", file=sys.stderr)
    return True


def _offending_lines(lines: list[str]) -> list[str]:
    """Lines whose first token is neither a pattern nor a keyword.

    uutils names the offending token but not the line, so point at the lines
    a strict parser is expected to choke on.
    """
    hits: list[str] = []
    for number, line in enumerate(lines, 1):
        if SKIP_LINE.match(line):
            continue
        fields = line.split()
        first = fields[0] if fields else ""
        if PATTERN.match(first) or KEYWORD.match(first):
            continue
        hits.append(f"  {number}: {line}")
    return hits[:10]


def _report_parser(repo: Repo, parser: str, lines: list[str]) -> bool:
    """Rule 4: this parser accepts the file and yields a real LS_COLORS."""
    binary = shutil.which(parser)
    if binary is None:
        if os.environ.get("DIRCOLORS_PARSERS_REQUIRED") == "1":
            print(
                f"Shell palette: required dircolors parser missing: {parser}",
                file=sys.stderr,
            )
            return True
        print(f"Shell palette: dircolors parser not found, skipping: {parser}")
        return False

    environment = dict(os.environ, TERM="xterm-kitty")
    proc = subprocess.run(
        [binary, DIRCOLORS],
        cwd=repo.root,
        env=environment,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        print(f"Shell palette: {binary} rejects {DIRCOLORS}:", file=sys.stderr)
        for line in proc.stderr.splitlines():
            print(f"  {line}", file=sys.stderr)
        for hit in _offending_lines(lines):
            print(hit, file=sys.stderr)
        return True

    value = "\n".join(
        match.group(1) for match in LS_COLORS_LINE.finditer(proc.stdout)
    )
    if len(value) < 100:
        print(
            f"Shell palette: {binary} parsed {DIRCOLORS}"
            " into an empty LS_COLORS",
            file=sys.stderr,
        )
        return True
    return False


def run(repo: Repo) -> int:
    missing = [rel for rel in SOURCES if not (repo.root / rel).is_file()]
    if missing:
        for rel in missing:
            print(
                f"Shell palette: missing source file: {rel}", file=sys.stderr
            )
        print("Shell palette guard: FAILED", file=sys.stderr)
        return 1

    theme = repo.text(THEME)
    dircolors = repo.text(DIRCOLORS)
    theme_lines = _lines(theme)
    dircolors_lines = _lines(dircolors)

    theme_ext = _theme_extensions(theme)
    dircolors_ext = _dircolors_extensions(dircolors)

    failed = False
    failed |= _report_mismatches(theme_ext, dircolors_ext)
    failed |= _report_off_palette(
        _used_colours(theme, dircolors, theme_ext, dircolors_ext)
    )
    failed |= _report_dircolors_indexes(dircolors_lines)
    failed |= _report_theme_indexes(theme_lines)

    parsers = os.environ.get("DIRCOLORS_PARSERS") or "dircolors"
    for parser in parsers.split(":"):
        failed |= _report_parser(repo, parser, dircolors_lines)

    if failed:
        print("Shell palette guard: FAILED", file=sys.stderr)
        return 1
    return 0
