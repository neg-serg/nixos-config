##
# Module: system/net/caddy
# Purpose: one HTTPS entry point for the LAN-facing web services, so they can
#          listen on loopback and still be reachable from a phone or another
#          machine on net1.
#
# Why Caddy and not "just bind to the LAN address": every service here speaks
# plain HTTP with no transport security, and some carry a credential (the dsh
# Pocket LAN PIN). Caddy terminates TLS with its own local CA, so nothing on
# the wire is cleartext; the CA certificate is exported below so clients can
# trust it once instead of clicking through a browser warning every time.
#
# Addressing, deliberately by IP and port rather than by name: the household
# clients resolve `trantor.local` through mDNS, which cannot publish
# `vane.trantor.local`-style aliases, and a path-prefix layout breaks apps that
# generate absolute asset URLs. One HTTPS port per service keeps every app at
# its own origin with no DNS change; `vhosts.<name>.listen` picks the port.
#
# Key options: features.net.caddy.{enable,address,basicAuth,vhosts}
# Dependencies: pkgs.caddy. Reverse-proxy targets are expected to bind loopback.
#
# Operating it:
#   - credentials: `basicAuth` is one `user <bcrypt-hash>` line, taken from
#     files/net/caddy-basic-auth. The hash is world-readable on purpose (it is
#     bcrypt of a random 24-character password); the password itself lives in
#     secrets/caddy-basic-auth.sops.yaml — read it with `sops -d`, never put it
#     in the repo or in a shell history.
#   - client trust: import /etc/caddy/root.crt once on the phone or laptop,
#     otherwise the browser shows the self-signed warning (the link still works).
#   - adding a site: declare `vhosts.<name> = { listen; upstream; }` in
#     hosts/trantor/services/policy.nix, keep the upstream on 127.0.0.1, and drop
#     that service's own firewall port so Caddy is the only path.
#   - verification: `just check-lan-https` (anonymous request must be 401,
#     authenticated one 200; 502 means the upstream is down), and
#     `journalctl -u caddy` for TLS or config errors.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.features.net.caddy;

  # A vhost is the Caddy site address (address:port) plus the upstream it
  # proxies to. Anything app-specific rides in `extraConfig`.
  # BCrypt "user hash" line, kept in files/net/caddy-basic-auth: the hash is
  # derived from a random 24-character password, so publishing it in a
  # world-readable store path costs nothing (offline cracking of a 24-character
  # random secret is out of reach) while keeping the password out of /nix.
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
      virtualHosts = lib.mapAttrs' mkVirtualHost cfg.vhosts;
    };

    # The internal CA lives in Caddy's data directory (created at first start);
    # expose the root certificate at a stable path so a client can import it
    # once. A tmpfiles symlink, not environment.etc: the file does not exist at
    # build time and only carries the public half.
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
