##
# Module: system/kernel/params
# Purpose: Compose boot.kernelParams and related kernel package/module settings.
# Key options: cfg = config.profiles.performance.*, config.profiles.security.enable
# Dependencies: Uses pkgs; respects kexec_enabled.
{
  lib,
  pkgs,
  config,
  ...
}:
let
  # Toggles from profiles/performance.nix
  perfEnabled = config.profiles.performance.enable or false;
  # Avoid self-referencing config.boot.kernelPackages when deciding RT mode.
  # Using pkgs.linuxPackages breaks the evaluation cycle with boot.kernelPackages overrides.
  kver = pkgs.linuxPackages.kernel.version or "";
  haveAtLeast = v: (kver != "") && lib.versionAtLeast kver v;
  prtEnable = config.profiles.performance.preemptRt.enable or false;
  prtMode = config.profiles.performance.preemptRt.mode or "auto";
  useRtKernel = prtEnable && (prtMode == "rt" || (prtMode == "auto" && !haveAtLeast "6.12"));

  mitigations_settings = [ "mitigations=off" ]; # full mitigations disable
  silence = [
    "quiet"
    # Hide status in initrd completely for minimal output
    "rd.systemd.show_status=false"
    "rd.udev.log_priority=3"
    # Lower kernel and userspace verbosity on the console
    "udev.log_priority=3"
    "systemd.show_status=false"
    "vt.global_cursor_default=0"
  ];
  extra_security = [
    "page_alloc.shuffle=1"
    "slab_nomerge"
    # init_on_alloc and randomize_kstack_offset already default to on in .config
    "vsyscall=none"
    # No "debugfs=off": usbmon, the only way to read the undocumented Genelec
    # GLM/GNet wire protocol, is reachable exclusively through debugfs. The
    # hardening survives in a narrower shape — debugfs is never mounted at boot,
    # the mountpoint is created 0700 by modules/system/usbmon.nix, and only the
    # root helper glm-usbmon-priv mounts it, for the duration of one capture.
  ];
  idle_nomwait = [ "idle=nomwait" ]; # latency over power
  usb_noautosuspend = [ "usbcore.autosuspend=-1" ]; # avoid hiccups
  no_watchdog = [
    "nowatchdog"
  ];
  base_params = [
    # Keep classic interface names for consistency
    "net.ifnames=0"
  ]
  # Verbose boot params — excluded when quietBoot is active to avoid
  # duplicate/conflicting entries (quietBoot adds the quiet variants).
  ++ lib.optionals (!config.profiles.performance.quietBoot or false) [
    # Kernel and early userspace verbosity
    "loglevel=7"
    # Show systemd unit status during boot (stage-1 and stage-2)
    "rd.systemd.show_status=true"
    "systemd.show_status=true"
    # Make udev a bit more chatty (initrd + real root)
    "rd.udev.log_priority=info"
    "udev.log_priority=info"
  ];

  perf_params =
    lib.optionals config.profiles.performance.disableAudit [ "audit=0" ]
    ++ lib.optionals config.profiles.performance.skipCryptoSelftests [ "cryptomgr.notests" ]
    ++ lib.optionals config.profiles.performance.noreplaceSmp [ "noreplace-smp" ]
    ++ lib.optionals config.profiles.performance.pciePerformance [ "pcie_aspm=performance" ]
    ++ lib.optionals config.profiles.performance.lowLatencyScheduling [ "preempt=full" ]
    ++ lib.optionals config.profiles.performance.fastRCU [ "rcupdate.rcu_expedited=1" ]
    ++ lib.optionals config.profiles.performance.trustTSC [ "tsc=reliable" ]
    ++ lib.optionals config.profiles.performance.disableSplitLockDetect [ "split_lock_detect=off" ]
    ++ lib.optionals config.profiles.performance.disableMitigations mitigations_settings
    ++ lib.optionals config.profiles.performance.quietBoot silence
    ++ lib.optionals config.profiles.performance.disableWatchdogs no_watchdog
    ++ lib.optionals config.profiles.performance.idleNoMwait idle_nomwait
    ++ lib.optionals config.profiles.performance.disableUsbAutosuspend usb_noautosuspend
    ++ lib.optionals ((config.profiles.performance.thpMode or null) != null) [
      "transparent_hugepage=${config.profiles.performance.thpMode}"
    ]
    ++ [
      "nvme_core.default_ps_max_latency_us=200"
    ]
    ++ lib.optionals (config.profiles.performance.zswap.enable or false) [
      "zswap.enabled=1"
      "zswap.compressor=${config.profiles.performance.zswap.compressor}"
      "zswap.max_pool_percent=${builtins.toString config.profiles.performance.zswap.maxPoolPercent}"
      "zswap.zpool=${config.profiles.performance.zswap.zpool}"
    ];

  # CPU pinning params for gaming (SCX + cpuset, no kernel isolation)
  # SCX scx_lavd handles V-Cache CCD awareness at the scheduler level;
  # systemd-run AllowedCPUs pins games to V-Cache CCD via cgroup cpuset.
  # Kernel-level isolcpus/nohz_full are removed to allow SCX coexistence.
  gameCpuSet = config.profiles.performance.gamingCpuSet or "";
  houseCpuSet = config.profiles.performance.housekeepingCpuSet or "";

  cpuAffinityEnable = config.profiles.performance.cpuAffinity or true;

  game_affinity_params =
    let
      affinity_params = lib.optionals (houseCpuSet != "") [
        "irqaffinity=${houseCpuSet}"
        "kthread_cpus=${houseCpuSet}"
      ];
    in
    lib.optionals (gameCpuSet != "" && cpuAffinityEnable) affinity_params;
in
{
  # Use mkMerge to contribute to boot.kernelParams in two phases:
  # 1) base_params go first (mkBefore) to guarantee ordering
  # 2) the rest of params are appended normally and can be overridden/extended by hosts
  config = lib.mkMerge [
    {
      boot = {
        # Keep core modules here; amdgpu is moved to initrd on AMD host to avoid userspace load delays
        kernelModules = [
          "kvm-amd"
          "tcp_bbr"
          "ntsync"
          "i2c-dev" # needed by OpenRGB for RGB controller access via /dev/i2c-*
        ];
        # Legacy drivers are compiled out (overlay.config H19); snd_usb_audio
        # stays available for USB MIDI and webcam mics via modalias autoload.

        kernelParams = lib.mkBefore base_params;

        # Use amneziawg from the selected kernelPackages when available
        extraModulePackages =
          let
            kp = config.boot.kernelPackages;
          in
          lib.optionals (kp ? amneziawg) [ kp.amneziawg ];
        # Default kernel console verbosity; hosts may override
        consoleLogLevel = lib.mkDefault 7;
        # Prefer mainstream kernel with Hydra substitutes to avoid local builds
        kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
      };
    }
    {
      boot = {
        # PREEMPT_RT + SCHED_DEADLINE kernel config toggles
        kernelPatches = lib.mkMerge [
          (lib.mkIf (prtEnable && !useRtKernel && haveAtLeast "6.12") [
            {
              name = "enable-preempt-rt";
              patch = null;
              structuredExtraConfig = {
                PREEMPT_RT = lib.kernel.yes;
              };
            }
          ])
        ];

        # Optionally switch to RT kernel package when requested or on auto (< 6.12)
        kernelPackages = lib.mkIf useRtKernel (lib.mkForce pkgs.linuxPackages_rt);

        kernelParams =
          lib.optionals perfEnabled perf_params
          ++ game_affinity_params
          ++ extra_security
          # page_poison takes precedence over init_on_alloc/init_on_free in
          # mm/mm_init.c (mem_debugging_and_hardening_init), disabling default
          # heap zeroing and logging "will take precedence" in dmesg.
          ++ lib.optionals (config.profiles.security.enable or false) [ "page_poison=1" ];
      };
    }
  ];
}
