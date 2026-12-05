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
# lib/package-checks.nix gates alias generation on package availability; a
# renamed package silently drops the alias (btm -> bottom was exactly that).
# Force every guard and fail on a stale one.

let
  guards = import ../../lib/package-checks.nix { inherit pkgs; };
  missing = builtins.filter (name: !guards.${name}) (builtins.attrNames guards);
in
if missing == [ ] then
  pkgs.runCommand "check-package-checks" { } ''
    echo "check: all ${toString (builtins.length (builtins.attrNames guards))} package guards resolve"
    touch $out
  ''
else
  throw "stale package guards in lib/package-checks.nix: ${builtins.concatStringsSep ", " missing}"
