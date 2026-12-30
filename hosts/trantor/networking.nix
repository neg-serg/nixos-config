{ config, lib, ... }: {
  networking = {
    hostName = "trantor";
    hostId = config.networking.hostName |> builtins.hashString "sha1" |> builtins.substring 0 8; # Required for ZFS pool import

    # Use systemd-networkd for networking
    useNetworkd = true;
    useDHCP = false;
  };

  # Prevent staging nf_nat_ftp (FTP conntrack helpers are compiled out of the kernel).
  boot.kernelModules.nf_nat_ftp = lib.mkForce false;

  systemd.network = {
    networks = {
      "10-lan-v2" = {
        matchConfig.Name = "net0";
        # Home LAN uplink: DHCP plus stable secondary address for LAN web UIs.
        address = [ "192.168.0.10/24" ];
        networkConfig.DHCP = "ipv4";
        # Keep system DNS (local unbound) — don't take DNS from the router yet
        dhcpV4Config.UseDNS = false;
        # Don't block boot waiting for net0
        linkConfig.RequiredForOnline = "no";
      };
      "11-lan" = {
        matchConfig.Name = "net1";
        # Optional 10G link; 192.168.0.10 now lives on net0.
        networkConfig = {
          KeepConfiguration = "yes";
        };
        # Default route via the router on 10G when plugged (metric 10 beats net0 DHCP).
        routes = [
          {
            Destination = "0.0.0.0/0";
            Gateway = "192.168.0.1";
            Metric = 10;
          }
        ];
        # net1 is optional (e.g. unplugged 10G), don't wait for it
        linkConfig = {
          RequiredForOnline = "no";
          ActivationPolicy = "always-up";
        };
      };
    };
    wait-online = {
      enable = false; # Don't block boot waiting for network
      anyInterface = true; # (kept for reference if re-enabled)
    };
  };

  # Explicitly disable rfkill management as it is not needed and causes delays/issues
  systemd.services."systemd-rfkill".enable = false;
  systemd.sockets."systemd-rfkill".enable = false;

  # Ensure all wireless stacks are force-disabled
  networking.wireless.enable = false; # wpa_supplicant
  networking.wireless.iwd.enable = false; # iwd

}
