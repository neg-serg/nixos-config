# SCX (sched_ext) BPF scheduler service.
#
# Runs a userspace BPF scheduler via systemd to replace CFS on selected workloads.
# scx_lavd is recommended for X3D (dual-CCD, V-Cache aware).
# Requires: kernel with CONFIG_SCHED_CLASS_EXT=y (>= 6.12 built-in).
# Conflicts: isolcpus (kernel CPU isolation). SCX must see all CPUs.
# Options: features.optimization.scx, declared in modules/features/optimization.nix.
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.features.optimization.scx;
  systemdUser = config.lib.neg.systemdUser;
  # The service runs exactly one scheduler, but nixpkgs' `scx.rustscheds`
  # ships every sched_ext scheduler (102 MiB on disk, 216 MiB of nar).
  # scx_lavd — the one this host uses — is 13 MiB of that. Keep only the
  # configured binary: the copy keeps its own RPATH, so it still finds libelf/
  # zlib/glibc and nothing else is needed at runtime.
  schedBin =
    let
      src = lib.getBin pkgs.scx.rustscheds;
    in
    "${
      pkgs.runCommand "scx-${cfg.scheduler}" { } ''
        install -Dm755 ${src}/bin/${cfg.scheduler} $out/bin/${cfg.scheduler}
      ''
    }/bin/${cfg.scheduler}";
in
{
  config = lib.mkIf (config.lib.neg.enabled "optimization.scx") {
    # scx schedulers need the sched_ext kernel feature;
    # ensure CONFIG_SCHED_CLASS_EXT=y is set.
    boot.kernelPatches = [
      {
        name = "sched-ext";
        patch = null;
        structuredExtraConfig = {
          SCHED_CLASS_EXT = lib.kernel.yes;
        };
      }
    ];

    # Disable BPF run-time stats accounting; BPF JIT stays on via BPF_JIT_DEFAULT_ON.
    boot.kernel.sysctl = {
      "kernel.bpf_stats_enabled" = false;
    };

    systemd.services.scx = systemdUser.mkSystemService {
      description = "SCX BPF scheduler (${cfg.scheduler})";
      documentation = [ "https://github.com/sched-ext/scx" ];
      presets = [ "restartOnFailure" ];
      # Manual on-demand unit: deliberately no wantedBy/defaultWanted, so boot
      # never starts it. Start with `sudo systemctl start scx`, stop with
      # `sudo systemctl stop scx` (reverts to fair scheduling).
      after = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        ExecStart = schedBin;
        RestartSec = "5s";
        # Needs CAP_SYS_ADMIN + CAP_BPF for BPF prog load,
        # CAP_SYS_NICE for scheduler ops.
        AmbientCapabilities = [
          "CAP_SYS_ADMIN"
          "CAP_BPF"
          "CAP_SYS_NICE"
        ];
        CapabilityBoundingSet = [
          "CAP_SYS_ADMIN"
          "CAP_BPF"
          "CAP_SYS_NICE"
        ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        # Keep /sys accessible for CPU topology discovery.
        ReadWritePaths = [ "/sys" ];
        ProtectProc = "invisible";
      };
    };
  };
}
