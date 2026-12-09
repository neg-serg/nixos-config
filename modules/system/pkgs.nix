{ pkgs, config, ... }:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  environment.systemPackages = [
    # -- Disk / Filesystem --
    pkgs.cryptsetup # stuff for LUKS

    # -- Hardware Info --
    pkgs.dmidecode # extract system/memory/bios info
    (onDemand {
      name = "hw-probe";
      attr = "hw-probe";
    }) # hardware inventory probe, built on first use (pulls mesa-demos)
    pkgs.lm_sensors # Hardware monitoring sensors
    pkgs.pciutils # manipulate pci devices
    pkgs.usbutils # USB device utilities

    # -- Kernel / Boot --
    pkgs.kexec-tools # Directly boot into a new kernel

    # -- USB / Protocol Capture --
    # Tools for the GLM/GNet protocol work: usbmon dumps land in pcap, tshark
    # decodes the HID reports.
    pkgs.tcpdump # packet capture CLI (usbmon pcap writing)
    (onDemand {
      name = "tshark";
      attr = "tshark";
    }) # Wireshark CLI for USB HID/usbmon captures (on demand)

    # -- Scheduling --
    pkgs.schedtool # Query and set CPU scheduling policies

    # -- Backup --
  ];
}
