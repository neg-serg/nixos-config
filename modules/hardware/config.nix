# Hardware configuration (options and config)
# Separated from default.nix to avoid double-import in flat module structure
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.hardware.storage.autoMount;
in
{

  options.hardware.storage.autoMount.enable = lib.mkOption {
    type = lib.types.nullOr lib.types.bool;
    default = null;
    description = "Force enable/disable devmon (removable-media auto-mount). Null keeps module default (enabled).";
    example = true;
  };

  config = lib.mkMerge [
    {
      services = {
        udisks2.enable = true;
        # GVFS mounts/trash/network backends for GTK file managers alongside udisks2.
        gvfs.enable = true;
        upower.enable = true;
        # Default to enabled, but allow per-host override via hardware.storage.autoMount.enable
        devmon.enable = if (cfg.enable or null) == null then lib.mkDefault true else cfg.enable;
        fwupd.enable = true;
        # Trim SSDs weekly (non-destructive), better than mount-time discard for sustained perf
        fstrim.enable = lib.mkDefault true;
      };

      hardware = {
        i2c.enable = true;
        cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

        enableAllFirmware = false; # Disable installing ALL firmware to save space
        enableRedistributableFirmware = true; # Install standard distributable firmware
        firmwareCompression = "xz"; # Compress firmware (xz) to save space (requires kernel support)

        usb-modeswitch.enable = true; # mode switching tool for controlling 'multi-mode' USB devices.
      };

      powerManagement.cpuFreqGovernor = "performance";
    }
    (lib.mkIf (config.lib.neg.enabled "hardware.bluetooth") {
      hardware.bluetooth = {
        enable = true; # enable bluetooth
        # hci0 (MediaTek) must come up powered: nothing scans or pairs while
        # BlueZ leaves the controller in PowerState: off (was false, so the
        # adapter sat powered down and `bluetoothctl devices` stayed empty).
        powerOnBoot = true;
        settings = {
          # No `General.Enable`: BlueZ dropped that key and logs
          # "Unknown key Enable for group General in /etc/bluetooth/main.conf" at
          # every start. It enables the profiles itself; the LE Audio gates below
          # are the ones that still matter.
          # LE Audio (LC3) lives behind two runtime gates in BlueZ, neither
          # needs a kernel rebuild: the BAP profile is only registered when
          # bluetoothd runs with experimental D-Bus interfaces on, and it
          # additionally requires the kernel-experimental ISO socket UUID
          # (profiles/audio/bap.c: btd_kernel_experimental_enabled).
          General.Experimental = true;
          General.KernelExperimental = "6fbaf188-05e0-496a-9885-d6ddfdb4e03e";
        };
      };

      # Adwaita Bluetooth — GNOME-style BT device manager (tray applet + daemon)
      services.adw-bluetooth = {
        enable = true;
        # Upstream installs
        # share/dbus-1/services/com.ezratweaver.AdwBluetoothDaemon.dbus.service,
        # but dbus-broker requires the service file name to equal the bus name
        # (no `.dbus` suffix) and otherwise ignores the activation entry,
        # logging "is not named after the D-Bus name" on every bus start. The
        # daemon itself is started by its systemd user unit, so this only fixes
        # the journal (and D-Bus activation, should it ever be used).
        package = pkgs.adw-bluetooth.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            mv "$out/share/dbus-1/services/com.ezratweaver.AdwBluetoothDaemon.dbus.service" \
              "$out/share/dbus-1/services/com.ezratweaver.AdwBluetoothDaemon.service"
          '';
        });
      };
    })
  ];
}
