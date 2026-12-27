##
# Module: monitoring/alertmanager
# Purpose: Prometheus Alertmanager — routes alerts to Telegram via local webhook bridge.
# Ported from legacy Salt config (alertmanager.yml.j2).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  cfg = config.monitoring.alertmanager or { };
  systemdUser = config.lib.neg.systemdUser;

  alertmanagerConfig = {
    global = { };
    route = {
      receiver = "telegram";
      group_by = [
        "alertname"
        "severity"
      ];
      group_wait = "10s";
      group_interval = "1m";
      repeat_interval = "1h";
    };
    receivers = [
      {
        name = "telegram";
        webhook_configs = [
          {
            url = "http://127.0.0.1:9094/alert";
            send_resolved = false;
            max_alerts = 20;
            # Bearer token loaded by LoadCredential in telegram-units.nix.
            http_config = {
              bearer_token_file = "/run/credentials/alertmanager.service/bridge-token";
            };
          }
        ];
      }
    ];
  };

  configFile = pkgs.writeText "alertmanager.yml" (builtins.toJSON alertmanagerConfig);
in
{
  options.monitoring.alertmanager = {
    enable = mkEnableOption "Enable Prometheus Alertmanager (routes alerts).";

    port = mkOption {
      type = types.port;
      default = 9093;
      description = "Alertmanager web UI and API port.";
    };

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Alertmanager listen address.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Open firewall for Alertmanager port.";
    };

    firewallInterfaces = mkOption {
      type = types.listOf types.str;
      default = [ "br0" ];
      description = "Interfaces to allow Alertmanager port on.";
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ pkgs.prometheus-alertmanager ]; # nixpkgs renamed alertmanager

    systemd.services.alertmanager = systemdUser.mkSystemService {
      description = "Prometheus Alertmanager";
      documentation = [ "https://prometheus.io/docs/alerting/latest/alertmanager/" ];
      presets = [ "restartOnFailure" ];
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        # Single instance: the HA cluster port (default 0.0.0.0:9094) would clash
        # with the Telegram webhook bridge on 127.0.0.1:9094 — disable it.
        ExecStart = "${lib.getExe pkgs.prometheus-alertmanager} --config.file=${configFile} --web.listen-address=${cfg.listenAddress}:${toString cfg.port} --storage.path=/var/lib/alertmanager --data.retention=120h --cluster.listen-address=";
        RestartSec = 5;
        StateDirectory = "alertmanager";
        DynamicUser = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        CapabilityBoundingSet = "";
        SystemCallFilter = "@system-service";
      };
    };

    # No tmpfiles rule for /var/lib/alertmanager: the service is DynamicUser, so
    # there is no `alertmanager` passwd entry to own a directory — the rule only
    # produced "/etc/tmpfiles.d/00-nixos.conf:52: Failed to resolve user
    # 'alertmanager': Unknown user" on every boot, and StateDirectory already
    # creates the directory with the dynamic user's ownership.

    networking.firewall.interfaces = mkIf cfg.openFirewall (
      lib.genAttrs cfg.firewallInterfaces (_iface: {
        allowedTCPPorts = [ cfg.port ];
      })
    );
  };
}
