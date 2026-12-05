{
  lib,
  pkgs,
  systemdUser,
  hyprlockUs,
  ...
}:
{
  systemdServices = {
    # Hypridle — idle daemon (locks to a fading black screen after 2 min; no DPMS off)
    hypridle = systemdUser.mkUserService {
      description = "Hyprland idle daemon";
      presets = [ "restartOnFailure" ];
      wantedBy = [ "hyprland-session.target" ];
      bindsTo = [ "hyprland-session.target" ];
      after = [ "hyprland-session.target" ];
      # Same login-phase guard as quickshell.service: the idle daemon has no
      # business running while the login screen is up (it locks/blank the screen),
      # and nix-maid's sd-switch can start a changed unit without the session
      # target. See modules/user/session/greetd/session-wrapper.sh.
      unitConfig.ConditionPathExists = "!%t/pleamar-login/login-phase";
      serviceConfig = {
        ExecStart = "${lib.getExe pkgs.hypridle}";
        RestartSec = "2";
      };
    };

    # Lock the session before the machine suspends: waking from sleep must
    # always land on the lock screen, not on the desktop. --immediate skips
    # hyprlock's screenshot step, which has nothing to show while sleeping.
    # hyprlock-us (compositor-helpers.nix) resets the XKB group to us first,
    # same reason as the idle lock: the lock cannot switch the layout itself.
    hyprlock-sleep = systemdUser.mkUserService {
      description = "Lock the Hyprland session before sleep";
      presets = [ "oneshot" ];
      wantedBy = [ "sleep.target" ];
      unitConfig = {
        # Ordering, not scheduling: mkUserService exposes after/wants/partOf/
        # wantedBy, so the "before" side of the sleep transaction belongs in the
        # unit section.
        Before = [ "sleep.target" ];
        # Same login-phase guard as hypridle: nothing to lock on the login screen.
        ConditionPathExists = "!%t/pleamar-login/login-phase";
      };
      serviceConfig.ExecStart = "${lib.getExe' hyprlockUs "hyprlock-us"} --immediate";
    };
  };
}
