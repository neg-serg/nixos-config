{
  lib,
  config,
  pkgs,
  ...
}:
let
  enabled = config.features.secrets.enable or true;
  packages = [
    pkgs.tomb # simple encrypted vaults (LUKS+dm-crypt) for secrets
    pkgs.pass-git-helper # Git credential helper backed by pass
    # Shared with nix-maid's mail module through lib/pass.nix: two separate
    # `pass.withExtensions` calls build two derivations with the same name and
    # buildEnv then keeps only one bin/pass.
    (import (config.lib.neg.path "lib/pass.nix") { inherit pkgs; }) # pass + OTP/import/tomb/update extensions
  ];
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = lib.mkAfter packages;
  };
}
