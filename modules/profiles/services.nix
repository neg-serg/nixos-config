##
# Module: profiles/services
# Purpose: Central registry of profiles.services.* options (alias servicesProfiles.*).
# Key options: cfg = config.servicesProfiles.<service> (enable and service-specific settings).
# Dependencies: Referenced by service modules under modules/servers/*.
{
  lib,
  opts,
  ...
}:
let
  inherit (lib) types;
in
{
  options.servicesProfiles = {
    adguardhome = {
      enable = opts.mkEnableOption "AdGuard Home DNS with rewrites/profile wiring.";
      # Optional filter list catalog to be written into AdGuardHome.yaml
      filterLists =
        opts.mkListOpt
          (types.submoduleWith {
            shorthandOnlyDefinesConfig = true;
            modules = [
              {
                options = {
                  name = opts.mkStrOpt { description = "Human-friendly filter list name"; };
                  url = opts.mkStrOpt { description = "URL to the filter list"; };
                  enabled = opts.mkBoolOpt {
                    default = true;
                    description = "Enable this list";
                  };
                  # Required on purpose: AdGuardHome keys its on-disk filter
                  # cache by this number. A generated id changes on every
                  # start, which discards the cache, re-downloads every list
                  # and leaves the filter engine empty whenever one list is
                  # unreachable at that moment.
                  id = lib.mkOption {
                    type = types.ints.positive;
                    description = "Stable AdGuardHome filter id, unique per host.";
                  };
                };
              }
            ];
          })
          {
            default = [ ];
            description = "List of upstream filter lists for AdGuardHome.";
            example = [
              {
                name = "AdGuard DNS filter";
                url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
              }
            ];
          };
      rewrites =
        opts.mkListOpt
          (types.submoduleWith {
            shorthandOnlyDefinesConfig = true;
            modules = [
              {
                options = {
                  domain = opts.mkStrOpt { description = "Domain to rewrite"; };
                  answer = opts.mkStrOpt { description = "Rewrite answer (IP or hostname)"; };
                  # AdGuardHome's legacy rewrites carry their own enabled flag;
                  # one that omits it is loaded disabled and answers nothing.
                  enabled = opts.mkBoolOpt {
                    default = true;
                    description = "Apply this rewrite";
                  };
                };
              }
            ];
          })
          {
            default = [ ];
            description = "List of DNS rewrite rules for AdGuard Home.";
            example = [
              {
                domain = "nas.local";
                answer = "192.168.1.10";
              }
            ];
          };
    };
    unbound = {
      enable = opts.mkEnableOption "Unbound DNS resolver profile.";
      mode = opts.mkEnumOpt [ "recursive" "dot" "doh" ] {
        default = "dot";
        description = "How Unbound fetches upstream DNS: direct recursion, DNS-over-TLS, or via DoH proxy.";
      };
      dnssec = {
        enable = opts.mkBoolOpt {
          default = true;
          description = "Enable DNSSEC validation in Unbound.";
        };
      };
      tuning = {
        # Response/validation behavior
        minimalResponses = opts.mkBoolOpt {
          default = true;
          description = "Prefer minimal responses to reduce packet sizes (Unbound: minimal-responses).";
        };
        prefetch = opts.mkBoolOpt {
          default = true;
          description = "Enable prefetch of expiring records (Unbound: prefetch).";
        };
        prefetchKey = opts.mkBoolOpt {
          default = true;
          description = "Prefetch DNSKEY/DS (Unbound: prefetch-key).";
        };
        aggressiveNsec = opts.mkBoolOpt {
          default = true;
          description = "Synthesize NXDOMAIN/NOERROR/NODATA from NSEC/NSEC3 (Unbound: aggressive-nsec).";
        };
        serveExpired = {
          enable = opts.mkBoolOpt {
            default = true;
            description = "Serve expired records while refreshing in background (Unbound: serve-expired).";
          };
          # Max seconds since expiration to serve stale answers
          maxTtl = opts.mkIntOpt {
            default = 3600;
            description = "Maximum seconds to serve expired data (Unbound: serve-expired-ttl).";
          };
          # TTL of the served expired reply
          replyTtl = opts.mkIntOpt {
            default = 30;
            description = "TTL in seconds used on served-expired replies (Unbound: serve-expired-reply-ttl).";
          };
        };
        # Cache TTL guards (null = do not set)
        cacheMinTtl = opts.mkOpt (types.nullOr types.int) null {
          description = "Minimum TTL to apply to cache entries (Unbound: cache-min-ttl).";
          defaultText = "null (use Unbound default)";
        };
        cacheMaxTtl = opts.mkOpt (types.nullOr types.int) null {
          description = "Maximum TTL to apply to cache entries (Unbound: cache-max-ttl).";
          defaultText = "null (use Unbound default)";
        };
        # Logging
        verbosity = opts.mkIntOpt {
          default = 1;
          description = "Unbound log verbosity (0–5).";
        };
        logQueries = opts.mkBoolOpt {
          default = false;
          description = "Enable query logging (Unbound: log-queries). Heavy; keep off by default.";
        };
        logReplies = opts.mkBoolOpt {
          default = false;
          description = "Enable reply logging (Unbound: log-replies).";
        };
        logLocalActions = opts.mkBoolOpt {
          default = false;
          description = "Log local actions (cache, validation) (Unbound: log-local-actions).";
        };
        logServfail = opts.mkBoolOpt {
          default = false;
          description = "Log SERVFAIL responses (Unbound: log-servfail).";
        };
      };
      dotUpstreams = opts.mkListOpt types.str {
        default = [
          "1.1.1.1@853#cloudflare-dns.com"
          "1.0.0.1@853#cloudflare-dns.com"
          "9.9.9.9@853#dns.quad9.net"
          "149.112.112.112@853#dns.quad9.net"
        ];
        description = "List of DoT forwarders in host@port#SNI format.";
      };
      doh = {
        listenAddress = opts.mkStrOpt {
          default = "127.0.0.1:5053";
          description = "Local address where dnscrypt-proxy2 (DoH proxy) listens.";
        };
        serverNames = opts.mkListOpt types.str {
          default = [
            "cloudflare"
            "quad9-doh"
          ];
          description = "dnscrypt-proxy2 server_names to use for DoH.";
        };
        ipv6Servers = opts.mkBoolOpt {
          default = false;
          description = "Allow IPv6 upstream servers in dnscrypt-proxy2.";
        };
        requireDnssec = opts.mkBoolOpt {
          default = true;
          description = "Require DNSSEC-capable upstreams in dnscrypt-proxy2.";
        };
        sources = opts.mkOpt (types.attrsOf types.anything) { } {
          description = "Optional dnscrypt-proxy2 sources object to override default public-resolvers.";
          example = {
            public-resolvers = {
              urls = [
                "https://raw.githubusercontent.com/DNSCrypt/dnscrypt-resolvers/master/v3/public-resolvers.md"
                "https://download.dnscrypt.info/resolvers-list/v3/public-resolvers.md"
              ];
              cache_file = "/var/lib/dnscrypt-proxy2/public-resolvers.md";
            };
          };
        };
      };
    };
    geoclue.enable = opts.mkEnableOption "Geoclue2 location service (BeaconDB provider).";
    openssh.enable = opts.mkEnableOption "OpenSSH (and mosh) profile.";
    mpd.enable = opts.mkEnableOption "MPD (Music Player Daemon) profile.";
    avahi.enable = opts.mkEnableOption "Avahi (mDNS) profile.";
    searx.enable = opts.mkEnableOption "SearXNG self-hosted metasearch (localhost, default search).";
    # Harmonia — Nix binary cache serving this host's /nix/store over HTTP.
    # Bound to loopback; LAN clients reach it through a Caddy vhost that adds
    # TLS and basic auth. Signed with sops.secrets."harmonia-sign-key".
    harmonia = {
      enable = opts.mkEnableOption "Harmonia Nix binary cache (serves /nix/store, loopback behind Caddy).";
      port = opts.mkOpt types.port 5000 {
        description = "HTTP port harmonia listens on (the Caddy upstream port).";
      };
      bindAddress = opts.mkStrOpt {
        default = "127.0.0.1";
        description = "Address harmonia binds to; keep loopback because Caddy publishes it.";
      };
      priority = opts.mkIntOpt {
        default = 30;
        description = "Cache priority advertised in /nix-cache-info (lower is preferred; cache.nixos.org is 40).";
      };
    };
    # Koito — self-hosted, ListenBrainz-compatible scrobbler on loopback. Local
    # scrobble hub: features.media.audio.listenbrainzMpd can submit here
    # (apiUrl = http://127.0.0.1:<port>) and Koito relays onwards. No secret is
    # needed to start — the first account is created in its web UI.
    koito = {
      enable = opts.mkEnableOption "Koito self-hosted scrobbler (localhost, ListenBrainz-compatible).";
      port = opts.mkOpt types.port 4110 {
        description = "Loopback port for the Koito web UI and its ListenBrainz-compatible submit API.";
      };
    };
    # Flohmarkt — self-hosted small-ads board served to the LAN from the
    # upstream release image plus a CouchDB sidecar (podman containers, see
    # modules/servers/flohmarkt). The first admin account is created through the
    # one-time /setup/<code> page, so bootstrapping needs no MTA.
    flohmarkt = {
      enable = opts.mkEnableOption "Flohmarkt small-ads board on the LAN (podman containers).";
      port = opts.mkOpt types.port 8090 {
        description = "Host port the board is published on.";
      };
      bindAddress = opts.mkStrOpt {
        default = "0.0.0.0";
        description = "Host address the board is published on (0.0.0.0 = LAN, 127.0.0.1 = loopback only).";
      };
      instanceName = opts.mkStrOpt {
        default = "trantor";
        description = "Instance name shown in the web UI and in federation metadata.";
      };
      externalUrl = opts.mkStrOpt {
        default = "http://trantor.local:8090";
        description = "External URL clients reach the board at (no trailing slash).";
      };
      image = opts.mkStrOpt {
        default = "codeberg.org/flohmarkt/flohmarkt:0.20.1@sha256:8d26184f3be0da494456d014abfe60ac60f42f35809ce2aa0f4c373586d54ac7";
        description = "Flohmarkt release image: versioned tag plus the registry digest, because the tag alone is mutable. Bump both together (upstream forbids the unstable branches).";
      };
      dataDir = opts.mkStrOpt {
        default = "/var/lib/flohmarkt";
        description = "Host directory holding the small-ads data and the host-generated secrets.";
      };
    };
    # minibbs — tiny BBS-style board for the LAN: boards + threads, bots post
    # through a bearer-token JSON API, humans read the read-only web UI.
    minibbs = {
      enable = opts.mkEnableOption "minibbs BBS-style message board (LAN, bot-first JSON API).";
      port = opts.mkOpt types.port 8091 {
        description = "Host port the board is published on.";
      };
      bindAddress = opts.mkStrOpt {
        default = "127.0.0.1";
        description = "Host address the board is published on (127.0.0.1 = loopback, 0.0.0.0 = LAN).";
      };
      title = opts.mkStrOpt {
        default = "trantor BBS";
        description = "Title shown in the web UI.";
      };
      dataDir = opts.mkStrOpt {
        default = "/var/lib/minibbs";
        description = "Directory holding the SQLite database and the generated bot token.";
      };
      postCommand = opts.mkOpt (types.nullOr types.package) null {
        description = "The minibbs-post helper (set by modules/servers/minibbs) for other modules and notifiers; null when the board is off.";
      };
    };
    # Glance — self-hosted dashboard on loopback; Caddy publishes it with TLS
    # and basic auth. The default page links the LAN services through Caddy.
    glance = {
      enable = opts.mkEnableOption "Glance dashboard (loopback behind Caddy).";
      port = opts.mkOpt types.port 5678 {
        description = "Loopback port Glance listens on (the Caddy upstream port).";
      };
      bindAddress = opts.mkStrOpt {
        default = "127.0.0.1";
        description = "Address Glance binds to; keep loopback because Caddy publishes it.";
      };
    };
    # Sunshine — optional game-streaming host for Moonlight. The NixOS module
    # runs it as a user service in the graphical session.
    sunshine = {
      enable = opts.mkEnableOption "Sunshine game streaming host for Moonlight (optional, user service).";
      capSysAdmin = opts.mkBoolOpt {
        default = false;
        description = "Grant Sunshine CAP_SYS_ADMIN for DRM/KMS screen capture; enable if Wayland capture is unavailable.";
      };
    };
    # TorrServer — torrent streaming server with a web UI/DLNA front-end;
    # loopback only, published through Caddy.
    torrserver = {
      enable = opts.mkEnableOption "TorrServer torrent streamer (loopback behind Caddy).";
      port = opts.mkOpt types.port 8095 {
        description = "Web UI listen port (8090 is Flohmarkt's upstream on this host).";
      };
      bindAddress = opts.mkStrOpt {
        default = "127.0.0.1";
        description = "Address TorrServer binds to; keep loopback because Caddy publishes it.";
      };
      dataDir = opts.mkStrOpt {
        default = "/var/lib/torrserver";
        description = "Directory holding TorrServer's database and cache.";
      };
      torrentsDir = opts.mkOpt (types.nullOr types.str) null {
        description = "Optional directory of .torrent files to autoload; null disables autoload.";
      };
      proxyUrl = opts.mkOpt (types.nullOr types.str) null {
        description = "Optional proxy URL for BitTorrent traffic (http, socks4, socks5, socks5h).";
      };
    };
    # rqbit — lightweight Rust BitTorrent daemon with an HTTP API/Web UI.
    rqbit = {
      enable = opts.mkEnableOption "rqbit BitTorrent daemon with HTTP API/Web UI (loopback).";
      port = opts.mkOpt types.port 3030 {
        description = "HTTP API / Web UI listen port.";
      };
      bindAddress = opts.mkStrOpt {
        default = "127.0.0.1";
        description = "Address the HTTP API binds to.";
      };
      peerPort = opts.mkOpt types.port 4240 {
        description = "BitTorrent peer port (TCP and uTP).";
      };
      downloadDir = opts.mkStrOpt {
        default = "/var/lib/rqbit/downloads";
        description = "Directory where rqbit stores downloaded torrents.";
      };
      openFirewall = opts.mkBoolOpt {
        default = false;
        description = "Open the HTTP API and peer ports in the firewall.";
      };
    };
  };
}
