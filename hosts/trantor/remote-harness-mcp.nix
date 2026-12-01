{
  config,
  lib,
  pkgs,
  ...
}:
let
  mainUser = config.lib.neg.mainUser;
  home = config.users.users.${mainUser}.home;
  repo = "${home}/src/remote-harness-mcp";
  envFile = "${home}/.config/remote-harness-mcp/standalone.env";
  publicHost = "trantor.taileb1ba3.ts.net";
in
{
  # Funnel maps and serves the node; the main user must be able to update that
  # serve config without a blanket sudo rule.
  services.tailscale.extraSetFlags = [ "--operator=${mainUser}" ];

  # Remote Harness MCP is a user-level loopback service. The public ingress is
  # Tailscale Funnel (features.net.tailscale); this unit only listens on 127.0.0.1.
  # The checkout is intentionally outside the Nix store and pinned by git. The
  # local patch rejects mesh_update(apply), which targets rhm-agent, not this
  # standalone core.server. Secrets live in envFile (0600), never in this module.
  systemd.user.services.rhm-standalone = config.lib.neg.systemdUser.mkUserService {
    description = "Remote Harness MCP standalone server";
    presets = [
      "defaultWanted"
      "restartOnFailure"
    ];
    environment = {
      MESH_ALLOWED_HOSTS = publicHost;
      MESH_PUBLIC_URL = "https://${publicHost}";
      MESH_UPDATE_AUTO = "0";
      MESH_UPDATE_CHECK = "0";
      MESH_UPDATE_RESTART = "0";
      PYTHONUNBUFFERED = "1";
    };
    serviceConfig = {
      WorkingDirectory = repo;
      EnvironmentFile = "-${envFile}";
      ExecStart = "${lib.getExe pkgs.python3} -u -m core.server --host=127.0.0.1 --port=8096";
      RestartSec = 5;

      # Keep the service from gaining privileges it did not start with. Full
      # shell/file access still runs as the main user, but sudo and setuid
      # escalation are no longer available through the MCP node.
      NoNewPrivileges = true;
      PrivateTmp = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      ProtectKernelLogs = true;
      ProtectClock = true;
    };
  };
}
