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

  # Export non-root ZFS pools before kexec so the new kernel imports
  # them cleanly (without -f). Skip pools that still have mounted
  # datasets (common for gamez during gameplay).
  kexecPrepareZfs = pkgs.writeShellScript "kexec-prepare-zfs" ''
    for pool in gamez zero; do
      if zpool status "$pool" >/dev/null 2>&1; then
        mounted="$(zfs list -H -o mounted "$pool" 2>/dev/null | grep -c yes || true)"
        if [ "$mounted" -eq 0 ]; then
          zpool export "$pool" 2>/dev/null || true
        fi
      fi
    done
  '';

  # Unbind discrete GPU (Radeon RX 9070 XT, Navi 48) from amdgpu
  # before kexec to force clean re-initialisation in the new kernel.
  # Without this, amdgpu may fail to reset GPU firmware/VRAM state
  # on kexec, causing lockup during initrd module load.
  kexecPrepareGpu = pkgs.writeShellScript "kexec-prepare-gpu" ''
    for slot in 0000:03:00.0 0000:7c:00.0; do
      path="/sys/bus/pci/drivers/amdgpu/$slot"
      if [ -e "$path" ]; then
        echo "$slot" > /sys/bus/pci/drivers/amdgpu/unbind 2>/dev/null || true
      fi
    done
  '';

  kexecRebuild = pkgs.writeShellScriptBin "kexec-rebuild" ''
    set -eu
    # Atomically rebuild the system and kexec into the new generation.
    # Passes any extra arguments (e.g. --flake, --use-remote-sudo) through.
    if [ "$${EUID:-}" -ne 0 ] && [ "$${UID:-}" -ne 0 ]; then
      echo "kexec-rebuild: must be run as root" >&2
      exit 1
    fi
    echo "=== Rebuilding NixOS ==="
    nixos-rebuild switch "$@"
    echo "=== kexec'ing into new generation ==="
    systemctl kexec
  '';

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
