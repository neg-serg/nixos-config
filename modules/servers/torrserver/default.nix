##
# Module: servers/torrserver
# Purpose: TorrServer torrent streamer bound to loopback; Caddy publishes the
#          web UI with TLS and basic auth. The service keeps its database and
#          cache under dataDir and runs as its own system user.
# Key options: cfg = config.servicesProfiles.torrserver
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg =
    config.servicesProfiles.torrserver or {
      enable = false;
      bindAddress = "127.0.0.1";
      port = 8095;
      dataDir = "/var/lib/torrserver";
      torrentsDir = null;
      proxyUrl = null;
    };

  systemdUser = config.lib.neg.systemdUser;

  args = [
    (lib.getExe' pkgs.torrserver "torrserver") # TorrServer Go streamer from nixpkgs
    "--ip"
    cfg.bindAddress
    "--port"
    (toString cfg.port)
    "--path"
    cfg.dataDir
  ]
  ++ lib.optionals (cfg.torrentsDir != null) [
    "--torrentsdir"
    cfg.torrentsDir
  ]
  ++ lib.optionals (cfg.proxyUrl != null) [
    "--proxyurl"
    cfg.proxyUrl
  ];
in
{
  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = lib.optionals (cfg.bindAddress != "127.0.0.1") [ cfg.port ];

    users.users.torrserver = {
      isSystemUser = true;
      group = "torrserver";
      home = cfg.dataDir;
      description = "TorrServer torrent streamer";
    };
    users.groups.torrserver = { };

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 torrserver torrserver -"
    ]
    ++ lib.optionals (cfg.torrentsDir != null) [
      "d ${cfg.torrentsDir} 0750 torrserver torrserver -"
    ];

    systemd.services.torrserver = systemdUser.mkSystemService {
      description = "TorrServer torrent streamer";
      presets = [ "restartOnFailure" ];
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];

      serviceConfig = {
        ExecStart = lib.escapeShellArgs args;
        User = "torrserver";
        Group = "torrserver";
        RestartSec = 10;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ cfg.dataDir ] ++ lib.optionals (cfg.torrentsDir != null) [ cfg.torrentsDir ];
        PrivateTmp = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        LockPersonality = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        UMask = "0027";
      };
    };
  };
}
