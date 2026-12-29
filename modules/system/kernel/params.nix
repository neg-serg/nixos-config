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
    # loglevel=2 (not 3) also hides KERN_CRIT console output: amdgpu prints
    # "Overdrive is enabled, please disable it before reporting any bugs..." at
    # KERN_CRIT on every boot as long as the overdrive bit (0x4000) is set in
    # amdgpu.ppfeaturemask (see hosts/trantor/hardware.nix) — that bit must stay on
    # for CoreCtrl UV/OC. The line stays in the journal (kernel messages go to
    # /dev/kmsg and bypass journald's LogFilterPatterns, which is unit-only).
    "loglevel=2"
    "udev.log_priority=3"
    "systemd.show_status=false"
    "vt.global_cursor_default=0"
  ];
  extra_security = [
    "page_alloc.shuffle=1"
    "slab_nomerge"
    "init_on_alloc=1"
    "randomize_kstack_offset=on"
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
    "kernel.nmi_watchdog=0"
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
    ++ lib.optionals config.profiles.performance.lowLatencyScheduling [
      "preempt=full"
      "threadirqs"
    ]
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
        # No module blacklist: every driver that used to need one is either
        # compiled out of the kernel (sp5100_tco, snd_hdspm/snd_aloop/
        # snd_hda_intel, the obscure network protocols and the legacy
        # filesystems — overlay.config H19) or built in (the TPM stack,
        # TCG_TPM=y), so blacklisting their module names could not do anything.
        # The one autoload still worth blocking (the ASUS onboard "USB Audio")
        # is pinned below by modalias instead; snd_usb_audio must stay
        # available for the Expressive E Osmose.

        # Pin the ASUS onboard "USB Audio" (0b05:1b7c) out of the autoload path:
        # probing it costs ~11 s and holds udevadm settle until the boot is over.
        # A modalias alias is used instead of blacklisting the driver, because
        # snd_usb_audio must stay available for real gear (Expressive E Osmose,
        # USB MIDI): "off" only kills the modalias lookup for that one VID:PID.
        # Only the audio interfaces are matched (ic01) — the device's HID
        # interface (ic03) keeps its usbhid binding.
        extraModprobeConfig = ''
          alias usb:v0B05p1B7Cd0016dc*dsc*dp*ic01isc*ip* off
        '';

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
          # mm/mm_init.c (mem_debugging_and_hardening_init), disabling heap zeroing
          # from extra_security and logging "will take precedence" in dmesg.
          ++ lib.optionals (config.profiles.security.enable or false) [ "page_poison=1" ];
      };
    }
  ];
}
