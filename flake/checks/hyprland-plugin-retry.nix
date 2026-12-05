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
# Execute the shared retry helper against a fake hyprctl, including a
# success-after-retry case and a timeout, and pin all three callers to it.
import ../../modules/user/nix-maid/hyprland/plugin-load-test.nix {
  inherit pkgs;
  pluginsFile = ../../modules/user/nix-maid/hyprland/plugins.nix;
}
