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
  # Written at runtime by the tunnel unit: the host localtunnel actually gave
  # us. It is a separate file because localtunnel only honours --subdomain the
  # first time a name is claimed; a restart usually gets a random name, so the
  # allowed host is not known at build time.
  tunnelEnvFile = "${home}/.config/remote-harness-mcp/tunnel.env";
  # Best-effort pin: honoured while the name is free, and the fallback allowlist
  # entry when the tunnel has not reported its host yet.
  tunnelSubdomain = "neg-trantor-mesh";
  publicHost = "${tunnelSubdomain}.loca.lt";

  # Runs localtunnel, then keeps the server in step with the host it was given.
  # Without this, a random subdomain answers 403 (the allowlist is exact) and the
  # connector looks like a broken node rather than a refused Host header.
  tunnelRunner = pkgs.writeShellScript "rhm-localtunnel" ''
    set -uo pipefail
    env_file=${lib.escapeShellArg tunnelEnvFile}
    args=(--port 8096)
    if [ -n "''${MESH_TUNNEL_SUBDOMAIN:-}" ]; then
      args+=(--subdomain "$MESH_TUNNEL_SUBDOMAIN")
    fi

    coproc TUNNEL { exec ${lib.getExe' pkgs.localtunnel "lt"} "''${args[@]}"; }
    while IFS= read -r line <&"''${TUNNEL[0]}"; do
      printf '%s\n' "$line"
      case "$line" in
        *"your url is: "*)
          # The client prints "your url is: https://<host>"; the scheme is
          # always https, so the host is the rest of the line.
          url="''${line##*your url is: }"
          host="''${url#https://}"
          host="''${host%%/*}"
          current=$(sed -n 's/^MESH_ALLOWED_HOSTS=//p' "$env_file" 2>/dev/null || true)
          if [ "$current" != "$host" ]; then
            umask 077
            printf 'MESH_ALLOWED_HOSTS=%s\nMESH_PUBLIC_URL=https://%s\n' \
              "$host" "$host" > "$env_file"
            # The server reads the allowlist once at start, so the new host only
            # takes effect after a restart.
            systemctl --user restart rhm-standalone.service || true
          fi
          ;;
      esac
    done
    wait "$TUNNEL_PID"
  '';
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
      # Order matters: systemd applies these files in order and the later value
      # wins, so the host reported by the tunnel overrides the build-time
      # fallback in `environment` above.
      EnvironmentFile = [
        "-${envFile}"
        "-${tunnelEnvFile}"
      ];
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
  # localtunnel instead.
  #
  # localtunnel only honours --subdomain the first time a name is claimed; every
  # restart after that comes back with a random one. The runner therefore reads
  # the assigned URL, writes it to tunnelEnvFile and restarts the server, which
  # is the only way the exact-match Host allowlist stays usable. A client that
  # reconnects will get a new URL, and the connector's configured URL has to be
  # updated by hand: only a stable ingress (Funnel) removes that step.
  systemd.user.services.rhm-localtunnel = config.lib.neg.systemdUser.mkUserService {
    description = "Publish the Remote Harness MCP node through a localtunnel";
    presets = [
      "defaultWanted"
      "restartOnFailure"
    ];
    environment = {
      MESH_TUNNEL_SUBDOMAIN = tunnelSubdomain;
    };
    serviceConfig = {
      ExecStart = tunnelRunner;
      # localtunnel can exit 0 when the edge drops the tunnel, so on-failure
      # alone would leave the unit dead and the connector answering 502.
      Restart = "always";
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
