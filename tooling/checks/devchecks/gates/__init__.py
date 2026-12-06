"""Gate registry: name -> run(repo) -> exit status.

The names are the CLI subcommands (`python3 -m devchecks <name>`). They are the
`lint.sh` gate names where the two are the same gate; the three flake-check-only
gates (`shell-palette`, `nix-wrapper`, `nix-maid-app-dirs`) keep the name of the
check because nothing else calls them.

`annotated` is not a typo: a module named `annotations` would be shadowed by
`from __future__ import annotations` in this package, so `from . import
annotations` would hand back the compiler feature instead of the module.
"""

from __future__ import annotations

from typing import Callable

from ..repo import Repo
from . import (
    annotated,
    appdirs,
    doclinks,
    domainmap,
    guards,
    hyprland,
    language,
    palette,
    paths,
    syntax,
    wrapper,
)

Gate = Callable[[Repo], int]

GATES: dict[str, Gate] = {
    "all-syntax": syntax.run,
    "annotations": annotated.run,
    "doc-links": doclinks.run,
    "domain-map": domainmap.run,
    "guards": guards.run,
    "hyprland-vars": hyprland.run,
    "markdown-language": language.run,
    "nix-maid-app-dirs": appdirs.run,
    "nix-wrapper": wrapper.run,
    "paths": paths.run,
    "shell-palette": palette.run,
}
