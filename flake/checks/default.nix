# Flake checks: one file per `checks.<system>` attribute.
#
# The file name is the attribute name, the same discovery rule as
# `flake/devshells/` — a new check is a new file, with no second edit here.
# `default.nix` (this aggregator) and `lib.nix` (the shared constructors) are
# the only files that are not checks.
{
  inputs,
  nixpkgs,
  self,
  mkSpecialArgs,
  ...
}:
pkgs:
let
  inherit (nixpkgs) lib;

  common = {
    inherit
      pkgs
      lib
      nixpkgs
      inputs
      self
      ;
  };
  checkLib = import ./lib.nix { inherit pkgs nixpkgs mkSpecialArgs; };

  isCheck =
    name: type:
    type == "regular"
    && lib.hasSuffix ".nix" name
    && !(builtins.elem name [
      "default.nix"
      "lib.nix"
    ]);

  files = builtins.attrNames (lib.filterAttrs isCheck (builtins.readDir ./.));
in
builtins.listToAttrs (
  map (file: {
    name = lib.removeSuffix ".nix" file;
    value = import (./. + "/${file}") (common // checkLib);
  }) files
)
