"""Repository gates for /etc/nixos.

Every gate is a module under `gates/` exposing `run(repo) -> int`, where the
return value is the process exit status. `just lint` runs them through the
`lint.sh` driver, the flake checks run them in a build sandbox, and
`tooling/checks/tests/` exercises them against synthetic trees.

The package is stdlib-only on purpose: it must run inside `nix flake check`,
where nothing outside the passed derivations is on PATH.
"""

__all__ = ["GATES"]

from .gates import GATES
