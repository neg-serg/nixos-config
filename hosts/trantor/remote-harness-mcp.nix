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
  # The public ingress is Tailscale Funnel, so the name is the node's own ts.net
  # hostname. One variable feeds the server's Host allowlist and the Funnel unit,
  # so they cannot drift apart.
  publicHost = "trantor.taileb1ba3.ts.net";
in
{
  # Funnel maps and serves the node; the main user must be able to update that
  # serve config without a blanket sudo rule.
  services.tailscale.extraSetFlags = [ "--operator=${mainUser}" ];

  # Remote Harness MCP is a user-level loopback service. The public ingress is
  # Tailscale Funnel (the unit below); this unit only listens on 127.0.0.1.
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
      # The env file holds the OAuth client secrets and may override `environment`
      # above: systemd applies EnvironmentFile after Environment=, so a MESH_*
      # line added there wins over this module. Keep that in mind before chasing
      # a Host-header gate that looks misconfigured.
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

  # Public ingress to the loopback server above. The mapping is tailscaled
  # runtime state, not repository state: after a tailscaled restart it was
  # simply gone ("No serve config" from `tailscale funnel status`) and the
  # public URL stopped answering. Re-apply it on every boot; `tailscale funnel`
  # is idempotent and 8096 is the loopback port above. The restartOnFailure
  # preset is there because tailscaled can still be authenticating at boot; a
  # failure is visible in the journal and leaves the node loopback-only.
  #
  # TLS for this name comes from Tailscale's ACME dns-01 flow, which needs the
  # control-plane session to publish the challenge record. That session only
  # stayed up after zapret2 stopped desyncing 192.200.0.0/24 (files/net/
  # zapret2-nftables.conf and --hostlist-exclude in modules/system/net/
  # zapret2); without both, no netmap, no certificate, and Funnel answers
  # nothing.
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
