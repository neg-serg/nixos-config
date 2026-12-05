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
# ── disabledModules guard ─────────────────────────────────────────
# nixpkgs matches an entry against module keys as a string and silently
# ignores a miss, so a module that moved upstream stops being disabled while
# the list still looks intentional. The suite resolves every entry against
# the pinned nixpkgs (and rejects duplicates); see
# lib/disabled-modules-tests.nix.

mkOkCheck "disabled-modules" (import ../../lib/disabled-modules-tests.nix { inherit nixpkgs; })
