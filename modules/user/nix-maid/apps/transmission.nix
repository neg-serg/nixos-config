{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  cfg = config.features.torrent;
  filesRoot = config.lib.neg.path "files";
  # Module-shaped systemd user units (lib/systemd-user.nix)
  systemdUser = config.lib.neg.systemdUser;

  transmissionPkg = pkgs.transmission_4; # Fast, easy and free BitTorrent client
  confDirNew = "${config.users.users.neg.home}/.config/transmission-daemon";

  # Define the tracker update script wrapper
  transmissionAddTrackers = pkgs.writeShellScriptBin "transmission-add-trackers" (
    builtins.readFile (
      pkgs.replaceVars ./transmission/add-trackers.sh {
        curl = lib.getExe pkgs.curl;
        transmissionRemote = lib.getExe' transmissionPkg "transmission-remote";
      }
    )
  );
in
lib.mkIf cfg.enable (
  lib.mkMerge [
    {
      environment.systemPackages = [
        # transmissionPkg # Fast, easy and free Bittorrent client
        transmissionAddTrackers # Helper script to add trackers to Transmission
      ];

      # Ensure runtime dirs exist. Maid itself doesn't do "ensure dirs" easily without files,
      # but we can abuse systemd.tmpfiles.rules to create them owned by the user.
      systemd.tmpfiles.rules = [
        "d ${confDirNew}/resume 0700 neg users -"
        "d ${confDirNew}/torrents 0700 neg users -"
        "d ${confDirNew}/blocklists 0700 neg users -"
      ];

      # Replicate user services
      systemd.user.services = {
        # Transmission
        transmission-daemon = systemdUser.mkUserService {
          presets = [
            "defaultWanted"
            "restartOnFailure"
          ];
          description = "transmission service";
          serviceConfig = {
            Type = "simple";
            ExecStart = "${lib.getExe' transmissionPkg "transmission-daemon"} -g ${confDirNew} -f --log-level=error";
            RestartSec = "30";
            # A stop costs a flat 15 s: `tr_sessionClose` waits for the queue of
            # `event=stopped` announces it queues for every torrent, each with a 45 s
            # tracker timeout, and gives up at its own 15 s deadline — measured on an
            # idle daemon with the network up (`time systemctl --user stop` = 15.7 s),
            # 54 ms with an empty session, 56 ms with the same 22 torrents stripped of
            # their announce URLs, and unchanged by --no-dht/--no-portmap/--paused.
            # No setting disables that wait in 4.1.4. `.resume` and `queue.json` are
            # written in the first ~50 ms, so the cap only skips the stats.json save
            # and peer teardown; the stopped announces are best-effort anyway.
            TimeoutStopSec = "5s";
            ExecReload = "${lib.getExe' pkgs.util-linux "kill"} -s HUP $MAINPID"; # Set of system utilities for Linux
          };
        };

        # Trackers update
        transmission-trackers-update = {
          description = "Update Transmission trackers from trackerslist";
          after = [ "transmission-daemon.service" ];
          wants = [ "transmission-daemon.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe transmissionAddTrackers}";
          };
        };
      };

      # Timer for trackers update
      systemd.user.timers.transmission-trackers-update = {
        description = "Timer: update Transmission trackers daily";
        timerConfig = {
          OnCalendar = "daily";
          RandomizedDelaySec = "15m";
          Persistent = true;
          Unit = "transmission-trackers-update.service";
        };
        wantedBy = [ "timers.target" ];
      };
    }

    # Config files linked via maid
    (neg.mkHomeFiles {
      ".config/transmission-daemon/settings.json".source = "${filesRoot}/transmission/settings.json";
      ".config/transmission-daemon/bandwidth-groups.json".source =
        "${filesRoot}/transmission/bandwidth-groups.json";
    })
  ]
)
