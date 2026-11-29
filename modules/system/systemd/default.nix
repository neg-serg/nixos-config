{
  neg,
  pkgs,
  lib,
  config,
  ...
}:
let
  imports = neg.importDir { dir = ./.; };
in
{
  inherit imports;

  # Journald: keep logs across reboots to inspect boot output
  services.journald.settings.Journal = {
    # Console forwarding is handled by modules/system/console/log-ttys.nix (8 per-category TTY viewers).
    # mkDefault: hosts/trantor/services/policy.nix tightens rate limits / retention per host.
    Storage = lib.mkDefault "persistent";
    # Limit log write bursts to reduce IO spikes
    RateLimitIntervalSec = lib.mkDefault "30s";
    RateLimitBurst = lib.mkDefault 2000;
    # Keep total journal size reasonable
    SystemMaxFileSize = "300M";
    SystemMaxFiles = 50;
  };

  services.logind.settings.Login = {
    IdleAction = "ignore";
  };

  # Verbose boot logging for crash diagnostics (only when quietBoot is disabled)
  boot.kernelParams = lib.mkIf (!config.profiles.performance.quietBoot or false) [
    # Show systemd unit status on console during boot
    "systemd.show_status=true"
    # Increase systemd's internal log level for debug info
    "systemd.log_level=info"
  ];

  # Replace ad-hoc nixindex units with native module

  systemd = {
    coredump = {
      enable = true;
      # Bound the on-disk core store. It had grown to 3.7 GiB, and the growth is not
      # where the entry count suggests: of 715 entries only 36 stored a file at all
      # (the rest are metadata-only records of build-time aborts in /build sandboxes),
      # and those 36 are all session-teardown aborts — steam (11), Hyprland (10),
      # hypridle (4), kitty (3) — at ~100-250 MiB each, i.e. ~450 MiB per logout.
      # MaxUse trims the store on every store operation; KeepFree is the floor left to
      # the filesystem. Age-based cleanup needs nothing here: systemd's own tmpfiles
      # rule already drops cores older than two weeks.
      settings.Coredump = {
        MaxUse = "1G";
        KeepFree = "5G";
      };
    };
    settings = {
      Manager = {
        RebootWatchdogSec = "10s";
      };
    };
    # systemd 262 gives every manager a 200 ms PSI threshold for memory, CPU and
    # IO on its own cgroup. On the user manager the IO write fails with EBUSY
    # (user@1000.service is not a leaf: app.slice and the transient scopes live
    # under it), so every user-manager start logged "Failed to adjust io pressure
    # threshold, ignoring" (~100 per session). Nothing consumes the IO watch
    # here; memory and CPU keep their defaults.
    user.settings.Manager.DefaultIOPressureThresholdSec = "infinity";
    services = {
      nix-daemon.serviceConfig = {
        CPUWeight = 200;
        IOWeight = 200;
        LimitNOFILE = 1048576;
        # The daemon's exit after SIGTERM is bimodal: 0.15 s on a normal stop,
        # ~15 s on two of the measured reboots (2026-11-27 15:45 and 11-25
        # 18:31), and the journal shows nothing between "Stopping" and
        # "Stopped" — everything ordered after it, the ZFS unmounts included,
        # waits those 15 s. The default is 90 s; 5 s bounds the drain and
        # leaves the fast path alone.
        TimeoutStopSec = "5s";
      };

      # Silence failing ad-hoc nixindex timer/service; prefer proper modules
      nixindex.enable = lib.mkForce false;

      # Emergency debug shell on tty9 (Ctrl+Alt+F9) — enabled as early as possible
      "debug-shell".enable = true;
    };
    packages = [ pkgs.packagekit ]; # System to facilitate installing and updating packages
    timers.nixindex.enable = lib.mkForce false;
  };
}
