##
# Module: system/net/net-health
# Purpose: periodic network/DNS/zapret2/firewall health check with
# self-heal for the zapret2 stack and ntfy push notifications.
#
# Architecture:
#   - ntfy-sh server (only when features.net.ntfy is on) listens on :2586
#     (all interfaces); topic `net-health`.
#   - systemd timer (every ~5 min) runs the check script:
#       * checks: default route, uplink state, gateway ping, DNS chain
#         (resolved -> unbound -> adguardhome) incl. DNSSEC validation,
#         zapret2 (service, nft rules, real TCP+QUIC bypass), nixos-fw.
#       * self-heal: restarts ONLY the zapret2 stack (service + nft rules
#         via ExecStartPre) and refetches a missing RKN hostlist; network/
#         DNS/firewall failures are only logged and pushed, never restarted.
#       * state transitions (new FAIL / RECOVERED) are logged to journald
#         and pushed to ntfy; a stable state only logs a summary line.
{
  lib,
  config,
  pkgs,
  neg,
  ...
}:
let
  inherit (lib) mkIf;
  cfg = config.features.net.netHealth or { };
  systemdUser = neg.systemdUser lib;
  # getExe' with explicit program names: iproute2's main binary is `ip`
  # and iputils' is `ping` (getExe would guess iproute2/iputils — broken).
  ip = lib.getExe' pkgs.iproute2 "ip";
  ping = lib.getExe' pkgs.iputils "ping";
  nft = lib.getExe pkgs.nftables;
  curl = lib.getExe pkgs.curl;
  systemctl = "${pkgs.systemd}/bin/systemctl";
  resolvectl = "${pkgs.systemd}/bin/resolvectl";
  dig = lib.getExe' pkgs.dig "dig";

  zapret2Enabled = config.lib.neg.enabled "net.zapret2";
  rknEnabled = config.lib.neg.enabled "net.rknDomains";
  adguardEnabled = config.services.adguardhome.enable or false;
  # ntfy is a separate opt-in feature (features.net.ntfy): the checks and the
  # self-heal run regardless, but the server and the pushes only exist when it
  # is on.
  ntfyCfg = config.features.net.ntfy or { enable = false; };

  # The DNSSEC probe asks the hop systemd-resolved forwards to (AdGuardHome):
  # resolved runs with DNSSEC=no and drops the AD bit, so the stub cannot prove
  # that validation happened. The port comes from the option AdGuardHome binds,
  # with its default as the fallback for a host that never sets it.
  adguardDnsPort = toString (
    lib.attrByPath [ "services" "adguardhome" "settings" "dns" "port" ] 53 config
  );

  # No `set -e`: failing checks are a normal outcome here, only `set -u`.
  netHealthScript = pkgs.writeShellScript "net-health-check" (
    builtins.readFile (
      pkgs.replaceVars ./check.sh {
        inherit
          ip
          ping
          nft
          curl
          systemctl
          resolvectl
          dig
          ;
        dnsProbeHost = "127.0.0.1";
        dnsProbePort = adguardDnsPort;
        zapret2Enabled = lib.boolToString zapret2Enabled;
        rknEnabled = lib.boolToString rknEnabled;
        adguardEnabled = lib.boolToString adguardEnabled;
        ntfyEnabled = lib.boolToString ntfyCfg.enable;
      }
    )
  );
in
{
  config = mkIf cfg.enable (
    lib.mkMerge [
      (systemdUser.mkTimer {
        name = "net-health";
        description = "Network/DNS/zapret2 health check and self-heal";
        timerDescription = "Periodic network health check";
        script = "${netHealthScript}";
        onBootSec = "2m";
        onUnitActiveSec = "5m";
        persistent = true;
        accuracySec = "1m";
        # The timer is the retry mechanism; Restart would only re-run a failed
        # check before the next 5-minute trigger.
        restart = null;
        stateDirectory = "net-health";
        # Script uses awk/getent bare; the default unit PATH only has
        # coreutils/grep/sed/systemd, so add gawk and glibc's getent output.
        # mkTimer renders `path` as the unit's Environment=PATH — inside
        # serviceConfig it would become a raw `path=` directive systemd ignores.
        path = [
          pkgs.gawk # awk used by the check script (route parsing)
          pkgs.glibc.getent # getent for DNS resolution check (separate glibc output)
        ];
      })
      {
        # Self-hosted ntfy server: LAN subscribers (e.g. phone) read topic
        # `net-health` at http://<trantor-LAN-ip>:2586/net-health. No auth (LAN
        # only). Optional: gated on features.net.ntfy so the server and its
        # ~130 MiB closure stay out unless the flag is on.
        services.ntfy-sh = mkIf ntfyCfg.enable {
          enable = true;
          settings = {
            # all interfaces; the module default is 127.0.0.1:2586
            listen-http = ":2586";
            # nixpkgs 26.05 ntfy-sh module requires base-url (YAML generation
            # forces every declared option). It is only used for attachments/
            # e-mail/iOS, none of which we use — LAN polling hits the IP
            # directly, so a localhost placeholder avoids hardcoding a
            # DHCP-dependent address.
            base-url = "http://127.0.0.1:2586";
          };
        };

        networking.firewall.interfaces = mkIf ntfyCfg.enable {
          net0.allowedTCPPorts = [ 2586 ]; # ntfy server (second NIC, DHCP LAN)
          net1.allowedTCPPorts = [ 2586 ]; # ntfy server (uplink, router 192.168.0.x)
          br0.allowedTCPPorts = [ 2586 ]; # ntfy server (libvirt bridge)
        };
      }
    ]
  );
}
