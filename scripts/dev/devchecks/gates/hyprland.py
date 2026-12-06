"""Guard: every `$variable` used in a Hyprland `*.conf` is defined.

hyprlang expands an undefined `$name` to the empty string, so a typo in a bind
or a window rule changes behaviour silently instead of failing the config. Only
`*.conf` participates: `hyprland.lua` is Lua, where any `$var` appears inside
shell command strings (`exec_cmd`), not as a hyprlang variable.
"""

from __future__ import annotations

import re
from pathlib import Path

from ..repo import Repo

HYPR_DIR = "files/gui/hypr"

DEFINITION = re.compile(r"^\$[a-zA-Z_][a-zA-Z0-9_]*\s*=")
USE = re.compile(r"\$[a-zA-Z_][a-zA-Z0-9_]*")

# Process environment: set by the session, never by a hyprlang file.
ENV_PREFIXES = ("$HOME", "$USER", "$XDG_", "$HYPRLAND_")

# Common Hyprland modifiers.
MODIFIERS = {"$mainMod", "$S", "$M", "$A", "$C", "$SM", "$SA", "$SC", "$SAM"}

# Hyprlock variables.
HYPRLOCK = {"$TIME", "$LAYOUT", "$FAIL", "$ATTEMPTS"}

# HyDE/wallbash runtime colors — filled in by the wallbash engine from the
# active wallpaper in the HyDE hyprlock layout templates (Anurati,
# Arfan_on_Clouds, IBM_Plex, …); never defined statically.
WALLBASH_PREFIX = "$wallbash_"

# HyDE hyprlock template variables: $col_border_active_base is a wallbash
# color, $LAYOUT_PATH is set by the HyDE layout selector, $resolve.font=… is
# the HyDE font-resolver directive, and $WEATHER_LOCATION is a shell env var
# consumed by the $WEATHER_CMD curl call inside a cmd[] string.
HYDE = {
    "$col_border_active_base",
    "$LAYOUT_PATH",
    "$resolve",
    "$WEATHER_LOCATION",
}

# Shell environment variable from /etc/os-release used inside a cmd[] string
# (${PRETTY_NAME:-$NAME}).
SHELL_ENV = {"$NAME"}


def _conf_texts(base: Path) -> list[str]:
    """The contents of every `*.conf` under `base`, in path order."""
    texts: list[str] = []
    for path in sorted(base.rglob("*.conf")):
        # A symlink met during the walk is not followed by the bash original.
        if path.is_symlink() or not path.is_file():
            continue
        raw = path.read_bytes()
        # A file with a NUL byte is binary: no variable lives there.
        if b"\0" in raw:
            continue
        texts.append(raw.decode("utf-8", "replace"))
    return texts


def _skipped(var: str) -> bool:
    """True for the builtins and prefixes the check deliberately ignores."""
    if var.startswith(ENV_PREFIXES):
        return True
    if var.startswith(WALLBASH_PREFIX):
        return True
    return var in MODIFIERS | HYPRLOCK | HYDE | SHELL_ENV


def run(repo: Repo) -> int:
    hypr = repo.path(HYPR_DIR)
    if not hypr.is_dir():
        # A checkout without the desktop layer has nothing to verify.
        print(f"Hyprland config directory not found: {hypr}")
        return 0

    print("Checking Hyprland variable definitions...")

    defined: set[str] = set()
    used: set[str] = set()
    for text in _conf_texts(hypr):
        for line in text.splitlines():
            match = DEFINITION.match(line)
            if match:
                # `$name =` -> `$name`.
                defined.add(match.group(0)[:-1].rstrip())
            used.update(USE.findall(line))

    errors = 0
    for var in sorted(used):
        if var in defined or _skipped(var):
            continue
        print(f"WARNING: Variable {var} used but not defined")
        errors += 1

    if errors > 0:
        print("")
        print(f"Found {errors} undefined variable(s)")
        return 1

    print("Hyprland variable check complete!")
    return 0
