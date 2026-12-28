# Literal host-system data for host 'trantor', kept out of hardware.nix so that
# file stays wiring: NIC link names, kexec helpers, the MT6639 BT firmware blob.
# Data only: named attrs are read by hardware.nix, so a `services.udev` or
# `systemd.services` block here would be merged into nothing.
{
  pkgs,
  config,
}:
{
  # Rename NICs to stable names via systemd-networkd link files
  networkLinks = {
    "10-net0" = {
      matchConfig.MACAddress = "a0:ad:9f:7e:4b:4e";
      linkConfig.Name = "net0";
    };
    "10-net1" = {
      matchConfig.MACAddress = "a0:ad:9f:7e:4b:4f";
      linkConfig.Name = "net1";
    };
  };

  # Export non-root ZFS pools before kexec so the new kernel imports them cleanly.
  # Runs after umount.target (see prepare-kexec in hardware.nix); zpool is a store
  # path because prepare-kexec's PATH only carries kexec-tools and coreutils.
  kexecPrepareZfs = pkgs.writeShellScript "kexec-prepare-zfs" ''
    for pool in gamez zero; do
      if ${config.boot.zfs.package}/sbin/zpool list "$pool" >/dev/null 2>&1; then
        ${config.boot.zfs.package}/sbin/zpool export "$pool" 2>/dev/null || true
      fi
    done
  '';

  # Unbind discrete GPU (Radeon RX 9070 XT at 03:00.0) from amdgpu before kexec so
  # firmware/VRAM re-init cleanly in the new kernel (lockup in initrd otherwise).
  # The 610M iGPU (7c:00.0) belongs to vfio-pci, not amdgpu. Never fail the unit.
  kexecPrepareGpu = pkgs.writeShellScript "kexec-prepare-gpu" ''
    slot=0000:03:00.0
    if [ -e "/sys/bus/pci/drivers/amdgpu/$slot" ]; then
      echo "$slot" > /sys/bus/pci/drivers/amdgpu/unbind 2>/dev/null || true
    fi
  '';

  # Build as the invoking user (private aurora pin is git+ssh), set profile and
  # bootloader entries without switching live units, then systemctl kexec.
  kexecRebuild = pkgs.writeShellApplication {
    name = "kexec-rebuild";
    runtimeInputs = [
      pkgs.bash # interpreter for build-toplevel.sh
      pkgs.coreutils # id and readlink
    ];
    text = ''
      # Re-exec as the desktop user when called via sudo so git+ssh fetches work.
      if [ "$(id -u)" -eq 0 ]; then
        if [ -z "''${SUDO_USER:-}" ] || [ "$SUDO_USER" = root ]; then
          echo "kexec-rebuild: run from a user session (or via sudo from it)" >&2
          exit 1
        fi
        exec /run/wrappers/bin/sudo -u "$SUDO_USER" -- "$0" "$@"
      fi

      build_args=""
      if [ "''${1:-}" = "--verbose" ]; then
        build_args="--verbose"
        shift
      fi
      if [ "$#" -gt 0 ]; then
        echo "usage: kexec-rebuild [--verbose]" >&2
        exit 2
      fi

      export PATH="/run/current-system/sw/bin:$PATH"
      repo=/etc/nixos
      cd "$repo"
      echo "=== Building trantor toplevel ==="
      bash "$repo/tooling/scripts/build-toplevel.sh" "$repo" trantor "$build_args"
      out="$(readlink -f "$repo/result")"

      echo "=== Setting boot profile to $out (no live unit switch) ==="
      /run/wrappers/bin/sudo ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --set "$out"
      /run/wrappers/bin/sudo env NIXOS_INSTALL_BOOTLOADER=1 "$out/bin/switch-to-configuration" boot

      echo "=== Kexec'ing into new generation ==="
      exec /run/wrappers/bin/sudo ${config.systemd.package}/bin/systemctl kexec
    '';
  };

  # The Genelec GLM adapter intermittently fails USB enumeration with error -71
  # and disappears until its physical port is power-cycled. Poll the VID/PID
  # rather than genlc's user socket so recovery also works before login. Limit a
  # failed recovery burst to three cycles and back off for 15 minutes: an
  # unplugged adapter must not leave the port toggling forever.
  genlcUsbRecovery = pkgs.writeShellApplication {
    name = "genlc-usb-recovery";
    runtimeInputs = [
      pkgs.coreutils # date, rm and sleep for recovery delays and backoff state
    ];
    text = builtins.readFile ./scripts/genlc-usb-recovery.sh;
  };

  # MediaTek MT6639/MT7927 BT RAM code, not in linux-firmware yet: btmtk asks for
  # mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin on dev_id 0x6639. Extracted
  # from the ASUS mtkwlan.dat via jetm/mediatek-mt7927-dkms extract_firmware.py;
  # sha256 669c5c99a0c59c85c1285d3d1b8b31915c2d31341a2244f4eddcbfd60ffbbc76.
  # compressFirmware = false: the xz wrapper hash-prefixes single-file package
  # names, which trips Nix's "output not allowed to refer" check.
  firmwareBlob = pkgs.runCommand "mt6639-bt-firmware" { compressFirmware = false; } ''
    mkdir -p $out/lib/firmware/mediatek/mt7927
    # Explicit dest name: the imported store path keeps a hash prefix in its
    # basename, but the driver requests the plain filename.
    cp ${config.lib.neg.path "files/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin"} \
      $out/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin
  '';

  # No MT7927 ASPM quirk here. The out-of-tree mt7927 module needed L1 off to keep
  # the card on the bus, but the in-tree mt7925e does not: "pcie_aspm=off"
  # (hardware/kernel.nix) already disables L1, and with ASPM disabled the kernel
  # creates no link/* attributes at all, so the old udev rule had nothing to write
  # (it also matched 0x7927 while the card enumerates as 14c3:6639).

  # mt7925e hands the chip to two firmware low-power states whose wake-up ends in
  # "driver own failed" and a card that drops off the bus. Both are driver debugfs
  # knobs: `runtime-pm` (pm->enable_user) and `deep-sleep` (pm->ds_enable_user);
  # writing 0 pins the chip awake, which is free on a desktop PSU. They appear at
  # /sys/kernel/debug/ieee80211/<wiphy>/mt76/ once the wiphy registers
  # (mt7925_init_debugfs(), mt7925/debugfs.c:308,314) and last until module unload.
  mt7925PmOff = pkgs.writeShellApplication {
    name = "mt7925-disable-pm";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./scripts/mt7925-disable-pm.sh;
  };
}
