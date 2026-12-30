##
# Module: servers/adguardhome
# Purpose: AdGuardHome profile + DNS rewrite passthrough.
# Key options: cfg = config.servicesProfiles.adguardhome (enable, rewrites)
# Dependencies: May integrate with Unbound (upstream_dns).
{
  lib,
  config,
  ...
}:
let
  cfg = config.servicesProfiles.adguardhome;
in
{
  config = lib.mkIf cfg.enable {
    users.groups.adguardhome = lib.mkForce { };
    users.users.adguardhome = lib.mkForce {
      isSystemUser = true;
      group = "adguardhome";
      home = "/var/lib/AdGuardHome";
      description = "AdGuard Home service account";
    };

    # Migrate away from systemd DynamicUser state dir so ownership is readable
    system.activationScripts.adguardhome-state = ''
      old=/var/lib/private/AdGuardHome
      new=/var/lib/AdGuardHome
      if [ -d "$old" ] && [ ! -e "$new" ]; then
        install -d -m 0700 "$new"
        cp -a "$old"/. "$new"/
      fi
      if [ -d "$new" ]; then
        chown -R adguardhome:adguardhome "$new"
        # AdGuardHome runs permcheck on every start and warns loudly when the
        # state dir is not 0700. The migration used to leave 0755 behind, and
        # any other path that recreates the directory inherits the same
        # problem, so the mode is enforced here rather than only on creation.
        chmod 0700 "$new"
      fi
    '';

    services.adguardhome = {
      enable = true;
      openFirewall = true;
      # Make sure our Nix settings are honored strictly to avoid stale state
      # conflicts: the pre-start script force-copies the rendered YAML over the
      # state file, so nothing changed in the web UI survives a restart. The
      # rendered config has no `users`, hence the "authentication is disabled"
      # note at every start — the admin UI and API are loopback-only, which is
      # what keeps that acceptable.
      mutableSettings = false;
      settings = {
        # AdGuard 1.0 validates `log` before applying defaults and rejects nil;
        # explicit values match its fallback (stdout, info level, 3d/100MiB limits).
        log = {
          enabled = true;
          file = "";
          max_age = 3;
          max_backups = 0;
          max_size = 100;
          compress = false;
          local_time = false;
          verbose = false;
        };
        # Bind the admin web UI away from :80 so Caddy can use it. Written as
        # `host:port` because services.adguardhome.host/port are deprecated; the
        # module derives the firewall port from the last segment.
        http.address = "127.0.0.1:3000";
        filtering = {
          protection_enabled = true;
          filtering_enabled = true;
          parental_enabled = false;
          safebrowsing_enabled = false;
          safe_search = {
            enabled = false;
          };
          # AdGuardHome 0.107 keeps DNS rewrites in the filtering config
          # (filtering.rewrites, gated by filtering.rewrites_enabled). The
          # dns.rewrites key this module used to write is not part of the
          # schema: the daemon ignores it silently, so no rewrite was ever
          # applied and only /etc/hosts names resolved.
          rewrites_enabled = true;
          rewrites = map (r: { inherit (r) domain answer enabled; }) cfg.rewrites;
        };
        # Subscribe to upstream lists (if provided)
        filters = map (f: {
          inherit (f)
            id
            name
            url
            enabled
            ;
        }) cfg.filterLists;
        dns = {
          # Bind locally and serve on default DNS port.
          bind_host = "127.0.0.1";
          bind_hosts = [ "127.0.0.1" ]; # restrict to IPv4 localhost to avoid conflicts with libvirt/systemd-resolved
          ipv6 = false;
          port = 53;
          upstream_dns = [ "127.0.0.1:5353" ];
          # Upstream (Unbound) is IP-based (127.0.0.1:5353), so bootstrap DNS
          # is only a fallback for hostname-based upstreams. Single privacy-first
          # resolver is sufficient; Google 8.8.8.8 removed for privacy.
          bootstrap_dns = [ "1.1.1.1" ];
          # Private reverse zones are Unbound's business as well. Without a
          # local PTR upstream AdGuardHome answers SERVFAIL for 10/8, 172.16/12
          # and 192.168/16, and systemd-resolved then keeps retrying instead of
          # answering (measured: no reply after 15 s), which stalls every
          # reverse lookup of a LAN address.
          local_ptr_upstreams = [ "127.0.0.1:5353" ];
        };
      };
    };

    systemd.services.adguardhome.serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "adguardhome";
      Group = "adguardhome";
      # systemd reapplies StateDirectoryMode on start (default 0755), overriding the
      # activation chmod; non-root AdGuard only warns about 0755 at permcheck.
      StateDirectoryMode = "0700";
      # Hardening
      ProtectSystem = "strict";
      PrivateTmp = true;
      NoNewPrivileges = true;
    };

    # systemd-resolved forwards to AdGuardHome (127.0.0.1:53), which applies the
    # filter lists and rewrites before asking Unbound (127.0.0.1:5353) for the
    # answer. That is the chain users get; resolved cannot address a non-default
    # port, because in DNS= the '#' introduces a TLS server name (SNI), not a
    # port, and resolved always queries port 53.
    # An earlier revision wrote "127.0.0.1#5353" here to skip AdGuardHome. It
    # never did: resolved parsed "5353" as an SNI hostname (visible in the
    # DNSEx property, port 0) and kept querying :53, so the documented bypass
    # did not exist and the degraded-feature-set warnings it was meant to
    # silence stayed in the journal. The plain address below is the whole
    # local chain, and it is also what the runtime has always used.
    services.resolved = {
      enable = lib.mkDefault true;
      settings.Resolve = {
        Domains = [ "~." ];
        DNS = [ "127.0.0.1" ];
        LLMNR = "no";
        MulticastDNS = "no";
      };
    };
    # Only takes effect when systemd-resolved is disabled and /etc/resolv.conf is
    # a plain file: a plain file cannot express SNI either, so the address must
    # stay bare here as well.
    networking.nameservers = [ "127.0.0.1" ];
  };
}
