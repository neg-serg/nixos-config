# Literal kernel/initrd data for host 'trantor', kept out of hardware.nix so that
# file stays wiring: kernel parameters, module-name lists, extra module packages.
# The comments document the hardware quirk behind each entry.
{
  lib,
  config,
  pkgs,
  neg,
}:
let
  # Built here rather than in an overlay: the module must be compiled against
  # the boot kernel, which is only known at the host level.
  # snd-hdspe's installPhase is a bare `install *.ko`, which skips kbuild's
  # `modules_install` and therefore the module certificate nixpkgs concatenates
  # into `modules.cer` — `neg.signKernelModule` produces it (lib/neg-helpers.nix).
  # Driver IRQ fix: mainline interruptConfirmation for audio+MIDI, hardirq
  # handler (no IRQF_ONESHOT thread masking level INTx), IE_AUDIO re-arm on
  # prepare, plus review-fixes (control bounds, mixer OOB, teardown/timer
  # ordering, IRQ sync on release). Patches live next to this file; the package
  # recipe stays in nixos-pkgs and is only extended here.
  snd-hdspe = neg.signKernelModule pkgs (
    (pkgs.snd-hdspe.override {
      kernel = config.boot.kernelPackages.kernel;
    }).overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [
          ./snd-hdspe-irq-handshake.patch
        ];
        # Must run after the recipe's postPatch (del_timer -> timer_delete and
        # from_timer replacements): patchPhase alone still sees pre-substitution
        # lines, while this patch's context uses the substituted text.
        postPatch = (old.postPatch or "") + ''
          patch -p1 --batch --fuzz=0 < ${./snd-hdspe-review-fixes.patch}
        '';
      })
  );
in
{
  # Host-specific kernel parameters and boot tuning
  kernelParams = [
    # Runtime firmware search path — NixOS has no /lib/firmware; needed for
    # MediaTek MT6639 BT firmware (mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin)
    "firmware_class.path=/run/booted-system/firmware"
    "acpi_osi=!" # Fix ACPI compatibility on ASUS boards
    "acpi_osi=Linux" # Report Linux-compatible ACPI interface
    # Make the panel's own 3840x2160@239.99 DisplayID Type I timing preferred: a
    # 4K@60 base DTD is always DRM_MODE_TYPE_PREFERRED on an EDID 1.4 monitor, and
    # 4K@240 cannot be a base DTD (the 16-bit pixel clock caps at 655.35 MHz).
    # The blob is this panel's EDID with that one bit set and both checksums fixed;
    # it must be in the initramfs — amdgpu reads the EDID there, before stage 2
    # has mounted /run/booted-system.
    "drm.edid_firmware=DP-2:edid/mpg321ux-240-preferred.bin"
    "lru_gen=1" # Enable multi-gen LRU page reclaim
    "lru_gen.min_ttl_ms=1000" # Min TTL for multi-gen LRU
    "mem_sleep_default=deep" # Prefer deep sleep (S3) for suspend
    "8250.nr_uarts=0" # Skip legacy UART probing
    # Disable ASPM entirely — prevents NVMe D3cold wake delays on AMD/X670E.
    # This is also the only ASPM lever this host needs for the MT7927: with ASPM
    # off the kernel exposes no link/* attributes at all (aspm_ctrl_attrs_are_visible
    # returns 0 when aspm_disabled), so the old per-device udev rule could never
    # have written link/l1_aspm — and the card enumerates as 14c3:6639, not 0x7927.
    "pcie_aspm=off"
    "amd_pstate=active" # AMD P-State active mode: fastest transitions, native Zen 5 support
    "pcie_port_pm=off" # Disable PCIe port power management — keeps NVMe accessible during import
    "nvme_core.io_timeout=4294967295" # Max NVMe I/O timeout
    "amdgpu.ppfeaturemask=0xffffffff" # Enable all AMD GPU overdrive features
    # ^ 0x4000 (overdrive bit) makes amdgpu log a KERN_CRIT notice on every boot.
    #   It cannot be suppressed selectively — hidden from the console via
    #   boot.consoleLogLevel = 2 and from the TTY viewers in modules/system/console/log-ttys.nix.
    "udev.children_max=64" # Parallelize udev device init
    "udev.event_timeout=10" # Kill stuck udev workers after 10s
    "rd.udev.event_timeout=10" # Same for initrd udev
    "usbcore.initial_descriptor_timeout=2000" # Cut USB descriptor timeout from 5s to 2s (phantom port 8 on ASUS AM5)

    # Boot speed: skip unnecessary hardware probing
    "pci=noaer" # Skip AER (Advanced Error Reporting) — prevents NVMe probe timeouts on AMD/X670E
    "noresume" # Skip hibernation image search (no hibernate on this host)

    # Systemd boot optimizations: explicit config reduces probing delays
    "systemd.gpt_auto=0" # Skip GPT partition auto-discovery (fstab+ZFS are explicit)
    "systemd.default_device_timeout_sec=30" # Reduce device job timeout from 90s default

    # ZFS NVMe I/O tuning: parallelize metadata reads, batch writes, cap ARC
    "zfs.zfs_vdev_async_read_max_active=8" # 2.7x default (3): parallel metadata reads for NVMe pool import
    "zfs.zfs_vdev_aggregation_limit_non_rotating=1048576" # 8x default (128K): 1MB I/O aggregation for NVMe
    "zfs.zfs_async_block_max_blocks=100000" # Cap async destroy to prevent OOM on post-crash pool import
    "zfs.zfs_vdev_async_read_min_active=2" # 2x default (1): minimum concurrent async reads
    "zfs.zfs_arc_max=17179869184" # Cap ARC at 16GB on 64GB system (default: ~32GB auto)
  ];

  # Load ASUS EC sensor driver for detailed telemetry + OpenRGB access
  kernelModules = [
    "ec_sys"
    "asus_ec_sensors"
    "mt7925e" # MT7927 WiFi, in-tree since 7.3 (CONFIG_MT7925E, overlay.config H22) — preloaded before lockKernelModules
    "snd-hdspe" # RME HDSPe driver (replaces in-tree snd-hdspm)
    "hid-playstation" # PlayStation controllers (DS4, DualSense, Edge) — pre-loaded before lockKernelModules
    "hid-sony" # Sony PS3 pads (Sixaxis/DS3) + PS Move
    "hidp" # Bluetooth classic HID profile (BT mice/keyboards/gamepads)
    "uhid" # Userspace HID — HID over GATT via bluez (modern BT gamepads)
    "rfcomm" # Bluetooth SPP (RFCOMM) — GalaxyBudsClient talks to the Buds over SPP; pre-loaded before lockKernelModules
    "uvcvideo" # USB webcams (UVC) — module pre-loaded before lockKernelModules; media core is modular so this cannot be built-in
    "usbmon" # USB traffic monitor (CONFIG_USB_MON, overlay.config H23) — pre-loaded before lockKernelModules for the GLM/GNet protocol captures
    # Random-key swap (CONFIG_DM_CRYPT, overlay.config H25). These are
    # cryptsetup's dependencies, not extras: dm_crypt itself, the xts(aes)
    # template, and the AES-NI implementation it then prefers. Miss one and the
    # mapping never appears, because modules_disabled=1 turns the autoload into
    # a silent EPERM. The XTS module is named after the template (xts), not
    # after the CONFIG_CRYPTO_XTS symbol.
    "dm_crypt"
    "xts"
    "aesni_intel"
    # Removable media (CONFIG_EXFAT_FS and CONFIG_UDF_FS, overlay.config
    # H26/H27): the drivers exist now, but under modules_disabled=1 the
    # mount-time autoload turns into a silent EPERM — the stick simply never
    # appears. nls_utf8 is what exFAT needs for its file names.
    "exfat"
    "udf"
    "nls_utf8"
    # snd-usb-audio is NOT pre-loaded: with features.security.lockKernelModules
    # off, modalias autoload brings it in for real gear (the Osmose), while a
    # preload makes systemd-modules-load wait for the onboard ASUS "USB Audio"
    # (0b05:1b7c) — 2026-10-01: the device showed up 2 m 18 s into the boot, so
    # the unit sat there for ~2.5 min. Autoload does the same job in background.
  ];

  # amneziawg disabled — incompatible with certain kernel versions (ipv6_stub removed).
  # zfs is NOT listed here: nixpkgs' ZFS module contributes
  # `boot.kernelPackages.zfs_2_4` itself (nixos/modules/tasks/filesystems/zfs.nix),
  # and that attribute is already signed in modules/system/kernel/localmodconfig.nix —
  # listing it again was what put two zfs-kernel drvs into the closure.
  # The signing of asus-ec-sensors lives there too.
  extraModulePackages =
    lib.optional (builtins.hasAttr "asus-ec-sensors" config.boot.kernelPackages)
      config.boot.kernelPackages."asus-ec-sensors"
    ++ [ snd-hdspe ];

  # Load heavy GPU driver early in initrd to reduce userspace module-load time.
  # snd-seq loads here too: security.lockKernelModules sets
  # kernel.modules_disabled=1 during the real boot, after which NO module can
  # be loaded (silent EPERM). The initrd runs before that lock, so ALSA MIDI
  # (aconnect, Vital/SuperDirt MIDI) must come up here.
  initrdKernelModules = [
    "vfio_pci" # bind iGPU (vfio-pci.ids) BEFORE amdgpu claims it
    "amdgpu"
    "snd-seq" # ALSA sequencer core — MIDI (loaded pre-lock)
    "snd-seq-midi" # ALSA sequencer raw MIDI clients
  ];

  # No module blacklist: 8250/serial8250 are built into the kernel
  # (CONFIG_SERIAL_8250=y), and the USB4/Thunderbolt module is pulled in as a
  # dependency of typec, so a blacklist entry cannot stop it (no Thunderbolt
  # hardware is used anyway). tpm_tis_core is built in as well — see the TPM
  # note in modules/system/kernel/params.nix.
}
