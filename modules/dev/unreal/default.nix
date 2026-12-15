{
  lib,
  config,
  pkgs,
  ...
}:
let
  packagesInfo = import ./packages.nix { inherit lib pkgs; };
in
{
  config = lib.mkIf (config.lib.neg.enabled "dev.unreal") {
    environment.systemPackages = lib.mkAfter packagesInfo.packages;
  };
}
