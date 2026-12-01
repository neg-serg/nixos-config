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
  # The connector is reached over a localtunnel, so the public name is a
  # *.loca.lt subdomain and not the tailnet name. One variable feeds both the
  # Host allowlist and the tunnel unit: they cannot drift apart.
  tunnelSubdomain = "neg-trantor-mesh";
  publicHost = "${tunnelSubdomain}.loca.lt";
in
{
  # Funnel maps and serves the node; the main user must be able to update that
  # serve config without a blanket sudo rule.
  services.tailscale.extraSetFlags = [ "--operator=${mainUser}" ];

  # Remote Harness MCP is a user-level loopback service. The public ingress is
  # the localtunnel unit further down; this unit only listens on 127.0.0.1.
  # The checkout is intentionally outside the Nix store and pinned by git. The
  # local patch rejects mesh_update(apply), which targets rhm-agent, not this
  # standalone core.server. Secrets live in envFile (0600), never in this module.
  systemd.user.services.rhm-standalone = config.lib.neg.systemdUser.mkUserService {
    description = "Remote Harness MCP standalone server";
    presets = [
      "defaultWanted"
      "restartOnFailure"
    ];
    # git_status/git_diff shell out to git (core/mcp_tools.py _run_git). The
    # user manager's PATH is systemd's minimal default (coreutils, findutils,
    # grep, sed, systemd) and carries no system profile, so every repository
    # question came back as "git is not installed or not in PATH".
    path = [ pkgs.git ];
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

  # Public ingress to the loopback server above. The Funnel unit below is the
  # intended long-term path, but it cannot obtain a TLS certificate while the
  # node has no control-plane session, so the connector is published through a
  # localtunnel instead. The requested subdomain is part of the contract: this
  # unit, `publicHost` (the Host allowlist of the server) and the connector URL
  # must name the same host. localtunnel honours --subdomain only while the name
  # is unclaimed; a concurrent claim silently falls back to a random name, and
  # that name is rejected by the allowlist above with HTTP 403.
  systemd.user.services.rhm-localtunnel = config.lib.neg.systemdUser.mkUserService {
    description = "Publish the Remote Harness MCP node through a localtunnel";
    presets = [
      "defaultWanted"
      "restartOnFailure"
    ];
    serviceConfig = {
      ExecStart = "${lib.getExe' pkgs.localtunnel "lt"} --port 8096 --subdomain ${tunnelSubdomain}";
      # A new tunnel needs a few seconds before the edge routes the subdomain;
      # 10 s keeps a flapping edge from burning through start attempts.
      RestartSec = 10;
    };
  };

  # The Funnel mapping is tailscaled runtime state, not repository state: after a
  # tailscaled restart it was simply gone ("No serve config" from `tailscale
  # funnel status`) and the public URL stopped answering. Re-apply it on every
  # boot; `tailscale funnel` is idempotent and 8096 is the loopback port above.
  # The restartOnFailure preset is there because tailscaled can still be
  # authenticating at boot; a failure is visible in the journal and leaves the
  # node loopback-only.
  #
  # This is the intended stable-URL path, but it does not serve traffic today:
  # the node carries no control-plane session, so ACME cannot issue the Funnel
  # certificate, and trantor.taileb1ba3.ts.net is not in the allowlist of the
  # server (HTTP 403). Keep it until that is fixed; the localtunnel above is the
  # ingress in use.
  systemd.services.rhm-funnel = config.lib.neg.systemdUser.mkSystemService {
    description = "Serve the Remote Harness MCP node through Tailscale Funnel";
    presets = [
      "oneshot"
      "restartOnFailure"
    ];
    wantedBy = [ "multi-user.target" ];
    wants = [
      "tailscaled.service"
      "network-online.target"
    ];
    after = [
      "tailscaled.service"
      "network-online.target"
    ];
    serviceConfig = {
      ExecStart = "${lib.getExe pkgs.tailscale} funnel --bg 8096";
      RemainAfterExit = true;
      RestartSec = 30;
    };
  };
}
