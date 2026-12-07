# Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).
{
  lib,
  ...
}:
{
  imports = [
    ./modules/default.nix
  ];
  # Speed up rebuild: skip unused doc formats (info, HTML manual, nixos-help)
  documentation = {
    info.enable = false;
    doc.enable = false;
    nixos.enable = false;
  };

  # No system.autoUpgrade: a pin moves through `tack update` / `just bump-own`
  # and then a human `just switch-sudo`. `nixos-rebuild` cannot move a tack pin
  # (there is no flake input and no --update-input), and an unattended rebuild
  # with allowReboot contradicts the manual-switch contract.
  system.stateVersion = lib.mkDefault "23.11"; # (man configuration.nix or on https://nixos.org/nixos/options.html).
}
