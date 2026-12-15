# Host descriptor: eval-time facts read by flake/nixos.nix before modules run.
# Excluded from hosts/trantor/default.nix auto-import (it is data, not a module).
{
  locale = "en_US.UTF-8";
  timeZone = "Europe/Moscow";

  # Domains dropped from modules/ for this host.
  excludedDomains = [ "appimage" ];

  # Repo paths whose change the rollout watcher must not apply on its own.
  riskyPaths = [
    "hosts/trantor/default.nix"
    "hosts/trantor/host.nix"
    "hosts/trantor/services/policy.nix"
    "hosts/trantor/services/vpn.nix"
    "hosts/trantor/networking.nix"
  ];
}
