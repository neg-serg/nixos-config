# Requires: secrets/home/vdirsyncer/google.sops.yaml
# Format:
#   client_id: "<google-oauth-client-id>"
#   client_secret: "<google-oauth-client-secret>"

{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  inherit (config.users.users.neg) home;
  cfg = config.features.mail.vdirsyncer;
  systemdUser = neg.systemdUser lib;
in
{
  config = lib.mkIf (cfg.enable or false) (
    lib.mkMerge [
      {
        environment.systemPackages = [ pkgs.vdirsyncer ]; # synchronize calendars and contacts between diverse storage backends

        # Create the config from template
        sops.templates."vdirsyncer-config" = {
          content =
            builtins.replaceStrings
              [ "@CLIENT_ID@" "@CLIENT_SECRET@" ]
              [
                (config.sops.placeholder.vdirsyncer_google_client_id or "")
                (config.sops.placeholder.vdirsyncer_google_client_secret or "")
              ]
              (builtins.readFile (config.lib.neg.path "files/vdirsyncer/config"));
          owner = "neg";
          mode = "0600";
        };

        # Ensure directories exist
        systemd.tmpfiles.rules = [
          "d ${home}/.config/vdirsyncer/calendars 0700 neg users -"
          "d ${home}/.config/vdirsyncer/calendars/pills 0700 neg users -"
          "d ${home}/.config/vdirsyncer/contacts 0700 neg users -"
        ];
      }

      # User service and timer
      (systemdUser.mkUserTimer {
        name = "vdirsyncer";
        description = "Vdirsyncer synchronization service";
        timerDescription = "Vdirsyncer synchronization timer";
        script = "${lib.getExe pkgs.vdirsyncer} sync";
        onBootSec = "2m";
        onUnitActiveSec = "5m";
        serviceConfig.ExecStartPre = "${lib.getExe pkgs.vdirsyncer} metasync"; # Synchronize calendars and contacts
      })

      (neg.mkHomeFiles {
        # Link the template to ~/.config/vdirsyncer/config
        ".config/vdirsyncer/config".source = config.sops.templates."vdirsyncer-config".path;
      })
    ]
  );
}
