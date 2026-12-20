##
# Module: servers/glance
# Purpose: Glance self-hosted dashboard bound to loopback. Caddy publishes it
#          with TLS and basic auth; the default page is a search box, clock/
#          calendar and bookmarks for the LAN services behind Caddy.
# Key options: cfg = config.servicesProfiles.glance.{enable,bindAddress,port}
{
  lib,
  config,
  pkgs,
  utils,
  ...
}:
let
  cfg =
    config.servicesProfiles.glance or {
      enable = false;
      bindAddress = "127.0.0.1";
      port = 5678;
    };

  caddyAddress = config.features.net.caddy.address or "127.0.0.1";
  caddyUrl = "https://${caddyAddress}";
in
{
  config = lib.mkIf cfg.enable {
    services.glance = {
      enable = true;
      settings = {
        server = {
          host = cfg.bindAddress;
          port = cfg.port;
          proxied = true;
        };

        branding = {
          app-name = "trantor";
          logo-text = "T";
        };

        pages = [
          {
            name = "Home";
            hide-desktop-navigation = true;
            show-mobile-header = true;
            center-vertically = true;
            width = "slim";

            head-widgets = [
              {
                type = "search";
                search-engine = "https://duckduckgo.com/?q={QUERY}";
                new-tab = true;
              }
            ];

            columns = [
              {
                size = "small";
                widgets = [
                  {
                    type = "group";
                    widgets = [
                      {
                        type = "clock";
                        hour-format = "24h";
                      }
                      {
                        type = "calendar";
                      }
                    ];
                  }
                ];
              }
              {
                size = "full";
                widgets = [
                  {
                    type = "bookmarks";
                    hide-arrow = true;
                    groups = [
                      {
                        title = "trantor";
                        links = [
                          {
                            title = "Flohmarkt";
                            url = "${caddyUrl}:8444";
                          }
                          {
                            title = "DSH pocket";
                            url = "${caddyUrl}:8445";
                          }
                          {
                            title = "Nix cache";
                            url = "${caddyUrl}:8446";
                          }
                          {
                            title = "TorrServer";
                            url = "${caddyUrl}:8448";
                          }
                        ];
                      }
                      {
                        title = "NixOS";
                        links = [
                          {
                            title = "NixOS Search";
                            url = "https://search.nixos.org/packages";
                          }
                          {
                            title = "NixOS Options";
                            url = "https://search.nixos.org/options";
                          }
                          {
                            title = "NixOS Wiki";
                            url = "https://wiki.nixos.org";
                          }
                        ];
                      }
                    ];
                  }
                ];
              }
            ];
          }
        ];
      };
    };

    # Upstream's start-pre chowns the generated config with `chown $USER`, but
    # the unit is DynamicUser + PrivateUsers: the transient `glance` name does
    # not resolve inside the service namespace ("chown: invalid user: 'glance'").
    # `/run/glance` is systemd's RuntimeDirectory and already carries the
    # dynamic user's numeric UID/GID, so copy the owner from it by reference —
    # no passwd lookup and no weakening of PrivateUsers.
    systemd.services.glance.serviceConfig.ExecStartPre = lib.mkForce (
      "+"
      + pkgs.writeShellScript "glance-start-pre" ''
        ${utils.genJqSecretsReplacementSnippet config.services.glance.settings "/run/glance/glance.yaml"}
        chown --reference=/run/glance /run/glance/glance.yaml
      ''
    );
  };
}
