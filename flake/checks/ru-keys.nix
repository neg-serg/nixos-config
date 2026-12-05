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
# ── Unit checks (pure nix, eval-only) ──────────────────────────────
# lib/ru-keys.nix is the single source of truth for ЙЦУКЕН hotkey
# duplicates; these assertions pin the table and every generator.
mkOkCheck "ru-keys" (import ../../lib/ru-keys-tests.nix { lib = nixpkgs.lib; })
