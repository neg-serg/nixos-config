{
  pkgs,
  lib,
  nixpkgs,
  inputs,
  self,
  mkOkCheck,
  mkScriptCheck,
  mkStubArgs,
  textCheckSource,
}:
# ── neg-helpers by-name resolver guard ─────────────────────────────
# neg.tree / neg.find back the "address a file by name" convention, and
# modules/default.nix no longer lists a single domain path (nameFilter does
# the domain selection). The guard pins the conventions: extension stripping,
# default.nix addressing its own directory, "_"-prefixed entries being
# private, find throwing on a miss, nameFilter dropping by name.

mkOkCheck "neg-tree-guard" (import ../../lib/neg-helpers-tests.nix)
