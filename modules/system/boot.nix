##
# Module: system/boot
# Purpose: Bootloader (systemd-boot), initrd modules, kexec.
# Key options: none (uses config.boot.* directly).
# Dependencies: pkgs (efibootmgr/efivar).
{
  lib,
  config,
  ...
}:
{
  # Sub-modules (pkgs, autofdo) are imported by boot/default.nix — the
  # readDir entry for this directory — so each file is imported exactly once.
  boot = {
    loader = {
      efi.canTouchEfiVariables = true;
      # systemd-boot owns the ESP side: it writes the BLS entries, boots the
      # picked one and keeps random-seed / boot-counting state. Its menu is the
      # only one now — no second-stage menu in front of it.
      systemd-boot = {
        # mkDefault lets Lanzaboote (boot/lanzaboote.nix) turn this off with
        # priority 100 without mkForce; external.nix also uses mkDefault.
        enable = lib.mkDefault true;
        configurationLimit = 25; # Keep at most 25 generations in boot menu
        # Fix the GOP mode once, as early as the firmware allows: systemd-boot
        # hands its framebuffer to the kernel, simpledrm inherits it, and the
        # console/initrd therefore never start at the firmware's default
        # 1024x768. "max" picks the highest mode the VBIOS exposes (the panel's
        # 4K on this board); systemd-boot 262 has no HiDPI scaling, so the menu
        # font stays small — "keep" restores the old firmware-chosen mode.
        consoleMode = "max";
        # No editor at the boot menu: with it, anyone at the machine can press
        # "e" and append `init=/bin/sh` (or `rd.break`, or any other parameter)
        # to get a root shell that bypasses every login. Its only real use was
        # rescuing a broken generation, and that stays possible through the
        # firmware boot menu and the recovery UKI (modules/system/boot/recovery.nix),
        # which are a physical-access path either way. systemd-boot rewrites
        # loader.conf on the next switch; no reboot is needed for this.
        editor = false;
      };
      # 0 = systemd-boot's TIMEOUT_MENU_HIDDEN: no menu, immediate default boot.
      # The menu is not gone — systemd-boot polls the console for ~100 ms at
      # startup, so a key held from firmware POST opens it (a digit key boots
      # that entry directly); "menu-disabled" would be the variant that locks
      # the menu out entirely. Firmware POST is ~11 s on this board, so the
      # hand-off window is easy to hit; recovery stays reachable from the
      # firmware menu without systemd-boot at all.
      timeout = lib.mkDefault 0; # 0 hides the menu; a keypress at launch shows it

    };
    # Boot-specific options only; no activation scripts touching /boot
    initrd = lib.mkMerge [
      {
        availableKernelModules = [
          "nvme"
          "sd_mod"
          "usb_storage"
          "usbhid"
          "xhci_hcd"
          "xhci_pci"
        ]
        # 7.2 defers AMD 800-series chipset controllers (Promontory 21, this
        # board's chipset) from xhci_pci to this driver, and lockKernelModules
        # forbids loading it after boot — so preload it in initrd. Gated on the
        # kernel version: a rollback of baseKernel to 6.18 (no such module)
        # must not break the initrd module closure.
        ++ lib.optionals (lib.versionAtLeast config.boot.kernelPackages.kernel.version "7.2") [
          "xhci_pci_prom21"
        ]
        # Load TPM modules in initrd only when TPM2 support is enabled
        ++ lib.optionals (config.security.tpm2.enable or false) [
          "tpm"
          "tpm_crb"
          "tpm_tis"
        ];
        kernelModules = [
          "usbhid"
          "xhci_hcd"
          "xhci_pci"
        ]
        ++ lib.optionals (lib.versionAtLeast config.boot.kernelPackages.kernel.version "7.2") [
          "xhci_pci_prom21" # AMD 800-series chipset USB (see above)
        ];
      }
      # Modules dropped from the kernel config (overlay.config H19). nixpkgs'
      # includeDefaultModules lists them for the initrd, and
      # allowMissingModules=false fails the initrd build when a listed module
      # is absent from the kernel, so the references are dropped explicitly.
      {
        availableKernelModules = {
          sata_nv = lib.mkForce false;
          sata_via = lib.mkForce false;
          sata_sis = lib.mkForce false;
          sata_uli = lib.mkForce false;
          pata_marvell = lib.mkForce false;
          uhci_hcd = lib.mkForce false;
          ehci_hcd = lib.mkForce false;
          ehci_pci = lib.mkForce false;
          ohci_hcd = lib.mkForce false;
          ohci_pci = lib.mkForce false;
          hid_lenovo = lib.mkForce false;
          hid_apple = lib.mkForce false;
          hid_roccat = lib.mkForce false;
          hid_microsoft = lib.mkForce false;
          hid_cherry = lib.mkForce false;
          hid_corsair = lib.mkForce false;
        };
      }
      (lib.mkIf (config.profiles.performance.optimizeInitrdCompression or false) {
        # Use function form to avoid nixpkgs initrd-compressor-meta bug
        # where pkgs.lz4 resolves to the dev output (no binary)
        compressor = pkgs: lib.getExe pkgs.lz4;
        compressorArgs = [
          "-l" # legacy format required by kernel's LZ4 decompressor
        ];
        # lz4 decompresses ~5x faster than zstd -19, trading ~30% larger initrd
        # for ~0.5-1s faster initrd load on NVMe (decompress > read speed)
      })
    ];
  };
  # kexec is used by kexec-rebuild / systemctl kexec. kernel.kexec_load_disabled
  # is a one-way 0->1 latch in the kernel (omit it so next boot defaults to 0;
  # never write 0 to it on live switch). Pin boot.kexec.enable explicitly.
  boot.kexec.enable = true;
}
