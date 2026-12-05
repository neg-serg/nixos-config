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
# Fake Nix proves all standard tier-B output modes share one eval, while
# corruption and tree changes invalidate the canonical answer safely.
mkScriptCheck "eval-gate-self-test" [ pkgs.git pkgs.jq ] ''
  bash ${../../scripts/dev}/nixos-eval-gate.test.sh
''
