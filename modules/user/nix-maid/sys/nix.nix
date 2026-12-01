##
# Module: user/nix-maid/sys/nix
# Purpose: pin the user's own Nix client to cache.nixos.org, the only
# substituter this host can reach.
#
# Why the user config: /etc/nix/nix.conf keeps the installer's
# `extra-substituters = https://install.determinate.systems/` after the NixOS
# include, and Determinate's NixOS module only redirects the include to
# nix/nix.custom.conf. List settings append across files, so
# `nix.settings.substituters` cannot remove the entry, and the daemon-side
# NIX_CONFIG pin in modules/nix/settings.nix does not reach a build started by
# this user: the client's substituter list is what nix-daemon uses (verified —
# an empty user list turns a substitutable path into a local build). That cache
# answers 404 in ~0.28 s for every path cache.nixos.org serves, so each lookup
# a gate or rollout makes pays a request that can only fail.
#
# `substituters`, not `extra-substituters`: a plain assignment is parsed after
# /etc/nix/nix.conf and replaces the accumulated list, which is the only way a
# user config can drop an entry the system file adds. Reproducer:
#   nix config show substituters
#   XDG_CONFIG_HOME=<dir with substituters = https://cache.nixos.org/> \
#     nix config show substituters
#
# Dependencies: nix-maid (`neg.mkHomeFiles`), the `nix.settings.substituters`
# list owned by modules/nix/settings.nix.
{
  lib,
  config,
  neg,
  ...
}:
let
  # Same list modules/nix/settings.nix pins the daemon to. lib.unique drops the
  # duplicate cache.nixos.org that nixpkgs' nix module appends with mkAfter.
  substituters = lib.unique config.nix.settings.substituters;
in
{
  config = neg.mkHomeFiles {
    ".config/nix/nix.conf".text = ''
      # Managed by NixOS — modules/user/nix-maid/sys/nix.nix.
      substituters = ${lib.concatStringsSep " " substituters}
    '';
  };
}
