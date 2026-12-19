##
# Module: servers/harmonia
# Purpose: Harmonia Nix binary cache serving this host's /nix/store over HTTP,
#          so LAN clients can substitute paths built here instead of building
#          them again. Harmonia reads the Nix database directly and signs every
#          narinfo with the key in `sops.secrets."harmonia-sign-key"`; clients
#          trust it by adding the matching public key to trusted-public-keys.
# Key options: cfg = config.servicesProfiles.harmonia.{enable,bindAddress,port,priority}
# Secret: secrets/harmonia-sign-key.sops.yaml["harmonia-sign-key"] — the
#         nix-store binary cache signing key line (`<name>:<base64>`), loaded
#         as a systemd credential and only materialised while the profile is on.
{
  lib,
  config,
  ...
}:
let
  cfg = config.servicesProfiles.harmonia;
in
{
  config = lib.mkIf cfg.enable {
    sops.secrets."harmonia-sign-key" = {
      sopsFile = config.lib.neg.path "secrets/harmonia-sign-key.sops.yaml";
      # systemd reads the key as root for LoadCredential; harmonia itself runs
      # as an isolated DynamicUser and never sees the file on disk directly.
      owner = "root";
      mode = "0400";
    };

    services.harmonia.cache = {
      enable = true;
      signKeyPaths = [ config.sops.secrets."harmonia-sign-key".path ];
      settings = {
        bind = "${cfg.bindAddress}:${toString cfg.port}";
        # Lower number is preferred; 30 keeps this LAN cache ahead of
        # cache.nixos.org (40), so paths built here win over rebuilding.
        priority = cfg.priority;
      };
    };
  };
}
