# Literal host-system data for host 'trantor', kept out of the module body so
# hardware.nix stays wiring: stable NIC link names, the kexec helper scripts
# and the out-of-tree MT6639 Bluetooth firmware blob.
# Comments travel with the data — they document the hardware quirks.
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
    text = ''
      shopt -s nullglob

      # Test-only overrides; the system unit uses the real sysfs and /run.
      sysfs_root=''${GENLC_USB_SYSFS_ROOT:-/sys}
      retry_file=''${GENLC_USB_RETRY_FILE:-/run/genlc-usb-recovery-retry-after}

      adapter_present() {
        local device
        for device in "$sysfs_root"/bus/usb/devices/*; do
          [[ -r "$device/idVendor" && -r "$device/idProduct" ]] || continue
          [[ $(<"$device/idVendor") == "1781" && $(<"$device/idProduct") == "0e39" ]] && return 0
        done
        return 1
      }

      if adapter_present; then
        rm -f "$retry_file"
        exit 0
      fi

      echo "genlc-usb-recovery: GLM adapter is absent; confirming before a port power cycle"
      sleep 5
      if adapter_present; then
        rm -f "$retry_file"
        echo "genlc-usb-recovery: GLM adapter returned without intervention"
        exit 0
      fi

      now=$(date +%s)
      retry_after=0
      if [[ -r "$retry_file" ]]; then
        read -r retry_after < "$retry_file" || retry_after=0
      fi
      [[ $retry_after =~ ^[0-9]+$ ]] || retry_after=0
      if (( now < retry_after )); then
        exit 0
      fi

      # The adapter is on port 1 of the USB 2.0 root hub behind this xHCI
      # controller (5-1 in the current boot). Discover the root hub by its PCI
      # address and idProduct instead of assuming that its bus number stays 5.
      # Port 2 carries the wireless receiver and is deliberately untouched.
      ports=()
      for hub in "$sysfs_root"/bus/pci/devices/0000:7c:00.4/usb*; do
        [[ -r "$hub/idProduct" ]] || continue
        [[ $(<"$hub/idProduct") == "0002" ]] || continue
        hub_name=''${hub##*/}
        bus_number=''${hub_name#usb}
        candidate="$hub/$bus_number-0:1.0/$hub_name-port1"
        [[ -d "$candidate" ]] && ports+=("$candidate")
      done
      if (( ''${#ports[@]} != 1 )); then
        echo "genlc-usb-recovery: expected one GLM USB 2.0 port, found ''${#ports[@]}" >&2
        exit 1
      fi
      disable="''${ports[0]}/disable"
      if [[ ! -w "$disable" ]]; then
        echo "genlc-usb-recovery: $disable is not writable" >&2
        exit 1
      fi

      controller="$sysfs_root/bus/pci/devices/0000:7c:00.4"
      controller_name=''${controller##*/}
      driver="$sysfs_root/bus/pci/drivers/xhci_hcd"

      backoff() {
        printf '%s\n' "$(( $(date +%s) + 900 ))" > "$retry_file"
        echo "genlc-usb-recovery: $1; backing off for 15 minutes" >&2
        exit 1
      }

      reset_controller() {
        if [[ ! -w "$controller/reset" || ! -w "$controller/reset_method" || ! -w "$driver/unbind" || ! -w "$driver/bind" ]]; then
          echo "genlc-usb-recovery: xHCI reset controls are unavailable" >&2
          return 1
        fi

        echo "genlc-usb-recovery: resetting $controller_name after port I/O failed"
        if ! printf '%s\n' "$controller_name" > "$driver/unbind"; then
          echo "genlc-usb-recovery: failed to unbind the xHCI controller" >&2
          return 1
        fi

        # This function offers PM reset only. Pin that method so a future kernel
        # cannot silently widen this recovery to a bus reset affecting siblings.
        if ! printf 'pm\n' > "$controller/reset_method" || ! printf '1\n' > "$controller/reset"; then
          echo "genlc-usb-recovery: failed to reset the xHCI controller" >&2
          printf '%s\n' "$controller_name" > "$driver/bind" 2>/dev/null || true
          return 1
        fi
        if ! printf '%s\n' "$controller_name" > "$driver/bind"; then
          echo "genlc-usb-recovery: failed to rebind the xHCI controller" >&2
          return 1
        fi

        sleep 8
        adapter_present
      }

      for attempt in 1 2 3; do
        echo "genlc-usb-recovery: power-cycling ''${ports[0]} (attempt $attempt/3)"
        # A dead xHCI controller can reject the disable write with ENODEV after
        # the kernel has already marked the port disabled. Never exit on that
        # error before writing 0: doing so keeps the adapter off after the
        # controller recovers and every later timer run repeats the same failure.
        disable_status=0
        printf '1\n' > "$disable" || disable_status=$?
        sleep 2
        if ! printf '0\n' > "$disable"; then
          echo "genlc-usb-recovery: failed to re-enable the GLM port" >&2
          if reset_controller; then
            rm -f "$retry_file"
            echo "genlc-usb-recovery: GLM adapter is back after the xHCI reset"
            exit 0
          fi
          backoff "xHCI reset did not restore the adapter"
        fi
        if (( disable_status != 0 )); then
          echo "genlc-usb-recovery: disable write failed; port re-enabled, retrying discovery" >&2
        fi
        sleep 8
        if adapter_present; then
          rm -f "$retry_file"
          echo "genlc-usb-recovery: GLM adapter is back"
          exit 0
        fi
      done

      backoff "adapter is still absent"
    '';
  };

  # MediaTek MT6639/MT7927 BT RAM code — not in linux-firmware yet (only
  # WiFi blobs are); needed by the backported btmtk driver (btmtk_fw_get_filename
  # requests mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin for dev_id 0x6639).
  # Blob extracted from ASUS driver DRV_WiFi_MTK_MT7925_MT7927_TP_W11_64_V5603998_20250709R
  # (mtkwlan.dat) via jetm/mediatek-mt7927-dkms extract_firmware.py; sha256
  # 669c5c99a0c59c85c1285d3d1b8b31915c2d31341a2244f4eddcbfd60ffbbc76.
  # compressFirmware = false: the xz-compress wrapper (compressFirmwareXz)
  # renames single-file packages with a hash prefix, which trips Nix's
  # "output not allowed to refer" check; plain blob is found fine by the
  # firmware loader.
  firmwareBlob = pkgs.runCommand "mt6639-bt-firmware" { compressFirmware = false; } ''
    mkdir -p $out/lib/firmware/mediatek/mt7927
    # Explicit dest name: the imported store path keeps a hash prefix in its
    # basename, but the driver requests the plain filename.
    cp ${config.lib.neg.path "files/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin"} \
      $out/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin
  '';

  # No MT7927 ASPM quirk here. The out-of-tree mt7927 module needed L1 off to
  # keep the card on the bus, but the in-tree mt7925e does not: L1 is already
  # disabled for every link by "pcie_aspm=off" (hardware/kernel.nix), and with
  # ASPM disabled the kernel creates no link/* attributes at all — all
  # /sys/bus/pci/devices/*/link/ are empty — so the old udev rule had nothing
  # to write (it also matched 0x7927 while the card enumerates as 14c3:6639).
  # Keep in mind that this file is data only: named attrs are read by
  # hardware.nix, and a `services.udev` block here would be merged into nothing.

  # mt7925e hands the chip to two firmware low-power states, and waking from
  # them is the path that ends in "driver own failed" and a card that drops off
  # the bus. Both are debugfs knobs of the driver itself: `runtime-pm` (doze)
  # stores pm->enable_user, `deep-sleep` stores pm->ds_enable_user; 0 pins the
  # chip awake, which is free on a desktop PSU.
  #
  # Verified against the kernel this host builds (7.3.1): the files are created
  # by mt7925_init_debugfs() right after the wiphy registers —
  # drivers/net/wireless/mediatek/mt76/mt7925/debugfs.c:308,314, mode 0600, at
  # /sys/kernel/debug/ieee80211/<wiphy>/mt76/ (cfg80211 creates the parent
  # unconditionally, core.c:2083). CONFIG_MT7925E=m and CONFIG_DEBUG_FS=y, and
  # the built mt7925-common.ko carries the names, so the code is not compiled
  # out. MAC80211_DEBUGFS is off and irrelevant here: that gate covers
  # mac80211's own per-phy files, not mt76's directory.
  #
  # The values live in driver memory, so they survive until the module is
  # unloaded — one write per probe is enough. The systemd unit that runs this
  # lives in hardware.nix: this file is plain data (see the header), so a
  # `systemd.services` block here would be merged into nothing.
  mt7925PmOff = pkgs.writeShellApplication {
    name = "mt7925-disable-pm";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      shopt -s nullglob

      # The netdev appears a few lines before the debugfs dirs do: mt7925_init()
      # calls mt76_register_device() first and mt7925_init_debugfs() after it.
      for _ in {1..50}; do
        dirs=(/sys/kernel/debug/ieee80211/phy*/mt76)
        [ "''${#dirs[@]}" -gt 0 ] && break
        sleep 0.2
      done

      if [ "''${#dirs[@]}" -eq 0 ]; then
        # No phy at all is a card that probe has not reached yet, and the device
        # unit retries then; a phy without mt76 means the driver bound but its
        # debugfs never appeared — that is worth a failed unit.
        phys=(/sys/class/ieee80211/phy*)
        if [ "''${#phys[@]}" -gt 0 ]; then
          echo "mt7925-disable-pm: phy exists but no mt76 debugfs dir" >&2
          exit 1
        fi
        echo "mt7925-disable-pm: no mt7925e phy yet, nothing to pin" >&2
        exit 0
      fi

      for dir in "''${dirs[@]}"; do
        echo 0 > "$dir/deep-sleep"
        echo 0 > "$dir/runtime-pm"
        echo "mt7925-disable-pm: $dir runtime-pm=$(cat "$dir/runtime-pm") deep-sleep=$(cat "$dir/deep-sleep")"
      done
    '';
  };
}
