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
# The own-input bump regression uses temporary git repositories and fake
# nix/eval executables: it is offline and never touches the checked-out lock.

mkScriptCheck "flake-bump-own-self-test"
  [
    pkgs.git
    pkgs.gnused
    pkgs.jq
  ]
  ''
    bash ${../../scripts/dev}/flake-bump-own.test.sh
  ''
