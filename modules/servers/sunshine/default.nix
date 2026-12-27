##
# Module: servers/sunshine
# Purpose: Sunshine game-streaming host for Moonlight (self-hosted), optional
#          and off unless `servicesProfiles.sunshine.enable` is set. Runs as a
#          user service in the graphical session; Steam Big Picture and the
#          virtual desktop are exposed as launchable apps.
# Key options: cfg = config.servicesProfiles.sunshine.{enable,capSysAdmin}
{
  lib,
  config,
  ...
}:
let
  cfg =
    config.servicesProfiles.sunshine or {
      enable = false;
      capSysAdmin = false;
    };
in
{
  config = lib.mkIf cfg.enable {
    services.sunshine = {
      enable = true;
      capSysAdmin = cfg.capSysAdmin;
      # Global firewall lists are cleared with mkForce in the host policy;
      # open only the trusted LAN uplink below.
      openFirewall = false;

      settings = {
        # keep-sorted start
        controller = "enabled";
        gamepad = "auto";
        keyboard = "enabled";
        mouse = "enabled";
        notify_pre_releases = "disabled";
        sunshine_name = "trantor";
        system_tray = "enabled";
        upnp = "disabled";
        # keep-sorted end
      };

      applications = {
        env = { };
        apps = [
          {
            name = "Virtual desktop";
            auto-detach = "true";
          }
          {
            name = "Steam Big Picture";
            detached = [ "setsid steam steam://open/bigpicture" ];
            auto-detach = "true";
          }
        ];
      };
    };

    # Sunshine's default port offsets from 47989 (see the NixOS module); the
    # host's global lists stay empty, so open them on net1 only.
    networking.firewall.interfaces.net1.allowedTCPPorts = lib.mkAfter [
      47984 # Sunshine HTTPS/control
      47989 # Sunshine HTTP
      47990 # Sunshine web UI/API
      48010 # Sunshine RTSP
    ];
    networking.firewall.interfaces.net1.allowedUDPPorts = lib.mkAfter [
      47998 # Sunshine video/control
      47999 # Sunshine control
      48000 # Sunshine audio
      48002 # Sunshine microphone
      48010 # Sunshine RTSP
    ];
  };
}
