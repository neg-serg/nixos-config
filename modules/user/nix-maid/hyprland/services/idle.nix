{
  lib,
  pkgs,
  systemdUser,
  ...
}:
{
  systemdServices = {
    # Hypridle — idle daemon (no listener while the idle lock is off, see hypridle.conf)
    hypridle = systemdUser.mkUserService {
      description = "Hyprland idle daemon";
      presets = [ "restartOnFailure" ];
      wantedBy = [ "hyprland-session.target" ];
      bindsTo = [ "hyprland-session.target" ];
      after = [ "hyprland-session.target" ];
      # Same login-phase guard as quickshell.service: the idle daemon has no
      # business running while the login screen is up, and nix-maid's sd-switch
      # can start a changed unit without the session target.
      unitConfig.ConditionPathExists = "!%t/pleamar-login/login-phase";
      serviceConfig = {
        ExecStart = "${lib.getExe pkgs.hypridle}";
        RestartSec = "2";
      };
    };

    # hyprlock-sleep temporarily disabled (2026-12-08): no lock before sleep.
    # Restore with the idle lock in hypridle.conf: the sleep.target oneshot
    # (Before = sleep.target, hyprlock-us --immediate, same login-phase guard)
    # is in git history under the same commit.
  };
}
