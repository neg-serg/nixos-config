{
  config,
  lib,
  pkgs,
  neg,
  ...
}:
let
  inherit (config.users.users.neg) home;
  webEnabled = config.lib.neg.enabled "web";
  mediaEnabled = config.lib.neg.enabled "media.audio.apps";
  # Module-shaped systemd user units (lib/systemd-user.nix)
  systemdUser = config.lib.neg.systemdUser;

  # Helper to generate INI (Flameshot, Aria2 often uses similar key=val)

  # Aria2 Settings
  aria2Settings = {
    dir = "${home}/dw/aria";
    # The unauthenticated loopback RPC has no local client here.
    enable-rpc = "false";
    # Store session in XDG data
    save-session = "${home}/.local/share/aria2/session";
    input-file = "${home}/.local/share/aria2/session";
    save-session-interval = "1800";
    # Additional Aria2 defaults often useful
    continue = "true";
    # HTTP(S) conditional re-fetch: don't re-download an already-current file
    conditional-get = "true";
    # Fairly share bandwidth across simultaneous downloads (RPC batches)
    optimize-concurrent-downloads = "true";
  };

  # Aria2 config in key=value format
  aria2ConfText = lib.generators.toKeyValue { } aria2Settings;
in
{
  config = lib.mkMerge [
    (lib.mkIf (webEnabled && config.lib.neg.enabled "web.tools") (
      lib.mkMerge [
        {
          systemd.user.services.aria2 = {
            description = "aria2 download manager";
            partOf = [ "graphical-session.target" ];
            wantedBy = [ "graphical-session.target" ];
            serviceConfig = {
              ExecStart = "${lib.getExe pkgs.aria2} --conf-path=%h/.config/aria2/aria2.conf";
              TimeoutStopSec = "5s";
              # Exit 7 = stopped (TERM/INT) while downloads were unfinished but none
              # failed; don't mark the unit as failed on a graceful stop.
              SuccessExitStatus = "7";
              # Downloads have no interactive peak: the background class carries
              # the hard memory cap and the CPU quota
              # (modules/system/systemd/resource-policy.nix).
              Slice = "background.slice";
            };
          };
          # aria2 is installed via cli/file-ops.nix
        }
        (neg.mkHomeFiles {
          ".config/aria2/aria2.conf".text = aria2ConfText;
          # Ensure session file exists (empty init)
          ".local/share/aria2/session".text = "";
        })
      ]
    ))

    (lib.mkIf mediaEnabled {
      systemd.user.services.playerctld = systemdUser.mkUserService {
        presets = [
          "defaultWanted"
          "restartOnFailure"
        ];
        description = "Keep track of media player activity";
        serviceConfig = {
          Type = "simple";
          ExecStart = "${lib.getExe' pkgs.playerctl "playerctld"} daemon"; # Command-line utility and library for controlling media players
          RestartSec = "2";
        };
      };
      environment.systemPackages = [ ]; # command-line tool for controlling media players
    })

  ];
}
