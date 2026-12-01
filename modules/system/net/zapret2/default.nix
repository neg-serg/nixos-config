##
# Module: system/net/zapret2
# Purpose: Zapret2 DPI bypass — nfqueue-based traffic filter with domain hostlists.
#
# Architecture (matches upstream bol-van/zapret, verified against nfqws -h):
#   nfqws --filter-tcp=... --hostlist=<file> ... @<config>
#   - config file passed via `@file` (must be the only argument → we pass
#     strategy flags directly in ExecStart and hostlist via --hostlist)
#   - hostlist is a native nfqws flag (one host per line, subdomains auto-apply)
{
  lib,
  config,
  pkgs,
  ...
}:
let
  inherit (lib) mkIf;
  systemdUser = config.lib.neg.systemdUser;
  cfg = config.features.net.zapret2 or { };

  # nixpkgs carries both lines: `zapret` is the v1 tree this module drives
  # (`nfqws`, v72.13), `zapret2` is the rewritten v2 project with `nfqws2` and
  # different flags. Switch through the package, not by renaming this module.
  zapret2 = pkgs.zapret;
  nfqws = "${zapret2}/bin/nfqws";

  # Use the runtime RKN blocklist when enabled (fresh, ~56k domains incl.
  # youtube/google), else the static hostlist below.
  rknHostlist = "/var/lib/rkn/domains/domains_all.txt";
  hostlistArg =
    if (config.lib.neg.enabled "net.rknDomains") then
      "--hostlist=${rknHostlist}"
    else
      "--hostlist=/etc/zapret2/zapret-hosts-user.txt";
  # Domain hostlists for desync (upstream default + user additions)
  hostlistDomains = [
    "youtube.com"
    "www.youtube.com"
    "m.youtube.com"
    "music.youtube.com"
    "youtu.be"
    "youtubei.googleapis.com"
    "ytimg.com"
    "i.ytimg.com"
    "googlevideo.com"
    "youtube-nocookie.com"
    "yt3.ggpht.com"
    "lh3.googleusercontent.com"
    "registry.ollama.ai"
  ];

  hostlistFile = pkgs.writeText "zapret-hosts-user.txt" (
    builtins.concatStringsSep "\n" hostlistDomains
  );

  # Redirect matching traffic to NFQUEUE queue 1 (nfqws --qnum=1).
  # Without a queue rule, nfqws fails with nfq_unbind_pf(): Invalid argument.
  nftablesRules = pkgs.writeText "zapret2-nftables.conf" (
    builtins.readFile (config.lib.neg.path "files/net/zapret2-nftables.conf")
  );

  # Tailscale must not be desynced. The RKN hostlist this module feeds nfqws
  # (domains_all.txt) contains `tailscale.com`, and nfqws applies a hostlist
  # entry to its subdomains, so hostfakesplit/md5sig was rewriting the TLS to
  # controlplane.tailscale.com: tailscaled kept an established socket with
  # unacked bytes, never received a netmap ("no netmap available"), and the
  # knock-on effects were no ACME certificate and a dead Funnel ingress.
  # Verified against nfqws: --hostlist-exclude is checked before desync and
  # covers subdomains. The tailnet's own path is not affected by the RKN block,
  # so excluding it loses nothing.
  excludeDomains = [
    "tailscale.com"
  ];

  excludeFile = pkgs.writeText "zapret-hosts-exclude.txt" (
    builtins.concatStringsSep "\n" excludeDomains
  );

  # Multi-strategy (nfqws applies the first strategy whose port filter
  # matches; common flags --qnum/hostlist must precede the first --new):
  #   TCP-TLS:  --filter-tcp=443 hostfakesplit/md5sig
  #   --new     TCP-HTTP: --filter-tcp=80 hostfakesplit/md5sig
  #   --new     UDP-QUIC: --filter-udp=443 fake/badsum
  # hostfakesplit verified live against the provider DPI: plain fake is
  # detected (the fake ClientHello still carries the real SNI), split
  # modes hide the hostname from DPI reassembly.
  # Auto modes: --dpi-desync-autottl (adaptive fake-packet TTL),
  # --bind-fix4 (correct egress iface for generated packets),
  # --hostlist-auto (nfqws appends domains on repeated failures).
  strategyFlags = [
    "--qnum=1"
    hostlistArg
    "--hostlist-exclude=${excludeFile}"
    "--filter-tcp=443"
    "--dpi-desync=hostfakesplit"
    "--dpi-desync-fooling=md5sig"
    "--new"
    "--filter-tcp=80"
    "--dpi-desync=hostfakesplit"
    "--dpi-desync-fooling=md5sig"
    "--new"
    "--filter-udp=443"
    "--dpi-desync=fake"
    "--dpi-desync-fooling=badsum"
    "--dpi-desync-autottl"
    "--bind-fix4"
    "--hostlist-auto=/var/lib/zapret2/hostlist-auto.txt"
  ];

  rolloutScript = pkgs.writeShellScript "zapret2-rollout" (
    builtins.readFile (
      pkgs.replaceVars ./rollout.sh {
        strategyFlags = builtins.concatStringsSep " " strategyFlags;
        inherit nfqws;
      }
    )
  );
in
{
  config = mkIf cfg.enable {
    # nfqws requires nfqueue in-kernel: CONFIG_NETFILTER_NETLINK_QUEUE,
    # CONFIG_NFNETLINK_QUEUE, CONFIG_NFT_QUEUE. Apply as kernel patch.
    boot.kernelPatches = [
      {
        name = "zapret2-nfqueue";
        patch = null;
        structuredExtraConfig = {
          NETFILTER_NETLINK_QUEUE = lib.kernel.yes;
          NFNETLINK_QUEUE = lib.kernel.module;
          NFT_QUEUE = lib.kernel.module;
        };
      }
    ];

    environment.systemPackages = [ zapret2 ];

    systemd.tmpfiles.rules = lib.mkAfter [
      "d /etc/zapret2 0755 root root - -"
      "C /etc/zapret2/zapret-hosts-user.txt 0644 root root - ${hostlistFile}"
      "C /usr/local/libexec/zapret2-rollout 0755 root root - ${rolloutScript}"
    ];

    systemd.services.zapret2 = systemdUser.mkSystemService {
      description = "Zapret2 DPI bypass (nfqws)";
      presets = [ "restartOnFailure" ];
      after = [
        "network-online.target"
      ]
      ++ lib.optionals (config.lib.neg.enabled "net.rknDomains") [ "rkn-domains-fetch.service" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.nftables ];
      serviceConfig = {
        Type = "simple";
        ExecStartPre = [
          "${rolloutScript} preflight"
          # nft -f appends to existing chains; drop the table first so
          # restarting the service cannot accumulate duplicate rules.
          "${pkgs.bash}/bin/bash -c '${pkgs.nftables}/bin/nft delete table inet zapret2 2>/dev/null || true'"
          "${pkgs.nftables}/bin/nft -f ${nftablesRules}"
        ];
        ExecStart = "${nfqws} ${builtins.concatStringsSep " " strategyFlags}";
        RestartSec = 10;
        StateDirectory = "zapret2";
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
        AmbientCapabilities = "CAP_NET_ADMIN CAP_NET_RAW";
        CapabilityBoundingSet = "CAP_NET_ADMIN CAP_NET_RAW";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
