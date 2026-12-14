# One HTTPS entry point for the LAN-facing web services, so they can listen on
# loopback and still be reachable from a phone. They speak plain HTTP and some
# carry a credential, so Caddy terminates TLS with its own local CA; the CA
# certificate is exported below so clients trust it once instead of every time.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.features.net.caddy;

  # A vhost is the Caddy site address (address:port) plus the upstream it proxies
  # to. basicAuthBlock: one `user <bcrypt-hash>` line from
  # files/net/caddy-basic-auth — bcrypt of a random 24-character password, so a
  # world-readable store path costs nothing while the password itself stays in
  # secrets/caddy-basic-auth.sops.yaml (`sops -d`, never in the repo or history).
  basicAuthBlock = lib.optionalString (cfg.basicAuth != "") ''
    basic_auth {
      ${cfg.basicAuth}
    }
  '';

  mkVirtualHost =
    _name: vhost:
    lib.nameValuePair "${cfg.address}:${toString vhost.listen}" {
      extraConfig = lib.concatStringsSep "\n" (
        [
          basicAuthBlock
          # Local CA: no ACME, no public DNS name, nothing leaves the LAN.
          "tls internal"
          "reverse_proxy ${vhost.upstream}"
        ]
        ++ lib.optional (vhost.extraConfig != "") vhost.extraConfig
      );
    };
in
{
  options.features.net.caddy = {
    # `enable` is declared in modules/features/net.nix with the other flags.
    # Deliberately by IP and port, not by name: household clients resolve
    # `trantor.local` through mDNS, which cannot publish per-service aliases,
    # aliases, and a path-prefix layout breaks apps with absolute asset URLs.
    address = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address Caddy binds its site ports on (the host's LAN address, e.g. 192.168.0.10).";
    };

    basicAuth = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        One `user <bcrypt-hash>` line (see `caddy hash-password`), applied to
        every vhost. Empty disables authentication. The credential itself is
        stored in secrets/caddy-basic-auth.sops.yaml.
      '';
    };

    # Adding a site: declare `vhosts.<name> = { listen; upstream; }` in
    # hosts/trantor/services/policy.nix, keep the upstream on 127.0.0.1, and drop
    # that service's own firewall port so Caddy is the only path. Verify: an
    # anonymous request is 401, an authenticated one 200 (502 = upstream down),
    # `journalctl -u caddy` for TLS or config errors.
    vhosts = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            listen = lib.mkOption {
              type = lib.types.port;
              description = "HTTPS port Caddy listens on for this service.";
            };
            upstream = lib.mkOption {
              type = lib.types.str;
              description = "Loopback address of the service, e.g. \"127.0.0.1:3005\".";
            };
            extraConfig = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = "Extra Caddyfile directives for this site (headers, auth, buffering).";
            };
          };
        }
      );
      default = { };
      description = "HTTPS sites to serve, keyed by a short service name.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.caddy = {
      enable = true;
      package = pkgs.caddy; # HTTPS server with automatic local-CA certificates
      # No admin API (:2019) is needed; config changes restart the unit.
      enableReload = false;
      # Also drop Caddy's auto HTTP->HTTPS redirect listener on :80.
      globalConfig = ''
        admin off
        auto_https disable_redirects
      '';
      virtualHosts = lib.mapAttrs' mkVirtualHost cfg.vhosts;
    };

    # The internal CA lives in Caddy's data directory (created at first start);
    # expose the root certificate at a stable path so a client imports
    # /etc/caddy/root.crt once (otherwise the browser shows the self-signed
    # warning; the link still works). A tmpfiles symlink, not environment.etc:
    # the file does not exist at build time and carries only the public half.
    systemd.tmpfiles.rules = [
      "L+ /etc/caddy/root.crt - - - - ${config.services.caddy.dataDir}/pki/authorities/local/root.crt"
    ];

    # Caddy's HTTPS ports on the trusted uplink only; the global firewall list
    # stays as policy.nix sets it.
    networking.firewall.interfaces.net1.allowedTCPPorts = lib.mkAfter (
      lib.mapAttrsToList (_name: vhost: vhost.listen) cfg.vhosts
    );
  };
}
