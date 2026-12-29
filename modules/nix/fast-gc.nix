##
# Module: nix/fast-gc
# Purpose: install Mic92's fast-nix-gc and fast-nix-optimise plus their manual
# oneshot units. Timers stay off (automatic = false), matching the host policy
# nix.gc.automatic = false / nix.optimise.automatic = false in policy.nix.
# Key options: features.nix.fastGc.enable (default false).
# Dependencies: tack pin `fast-nix-gc`, `pkgs.neg.fast-nix-gc` (overlays/tools.nix).
{
  lib,
  inputs,
  config,
  pkgs,
  ...
}:
{
  imports = [ inputs.fast-nix-gc.nixosModules.default ];

  config = lib.mkIf (config.lib.neg.enabled "nix.fastGc") {
    environment.systemPackages = [
      pkgs.neg.fast-nix-gc # fast-nix-gc and fast-nix-optimise CLIs
    ];

    services.fast-nix-gc = {
      enable = true;
      automatic = false;
      package = pkgs.neg.fast-nix-gc;
    };

    services.fast-nix-optimise = {
      enable = true;
      automatic = false;
      package = pkgs.neg.fast-nix-gc;
    };
  };
}
