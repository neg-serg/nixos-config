##
# Module: servers/rqbit
# Purpose: rqbit BitTorrent daemon with an HTTP API/Web UI, wrapping the
#          nixpkgs `services.rqbit` module. Optional and off by default; it is
#          kept behind the profile because the host already runs Transmission
#          and TorServer.
# Key options: cfg = config.servicesProfiles.rqbit
{
  lib,
  config,
  ...
}:
let
  cfg =
    config.servicesProfiles.rqbit or {
      enable = false;
      bindAddress = "127.0.0.1";
      port = 3030;
      peerPort = 4240;
      downloadDir = "/var/lib/rqbit/downloads";
      openFirewall = false;
    };

  systemdUser = config.lib.neg.systemdUser;
in
{
  config = lib.mkIf cfg.enable {
    services.rqbit = {
      enable = true;
      httpHost = cfg.bindAddress;
      httpPort = cfg.port;
      peerPort = cfg.peerPort;
      downloadDir = cfg.downloadDir;
      openFirewall = cfg.openFirewall;
    };

    # Keep the daemon's restart policy in the shared preset; its HTTP API is
    # bound to cfg.bindAddress for a local client or an explicit Caddy vhost.
    systemd.services.rqbit = systemdUser.mkSystemService {
      presets = [ "restartOnFailure" ];
      serviceConfig.RestartSec = 10;
    };

    # The daemon runs as its own `rqbit` user and keeps StateDirectory at 0750;
    # add the main user to the group so finished downloads stay reachable.
    users.users.${config.lib.neg.mainUser}.extraGroups = lib.mkAfter [ "rqbit" ];
  };
}
