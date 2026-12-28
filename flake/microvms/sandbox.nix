# Guest config for the microvm-sandbox runner (flake/packages.nix).
# Ephemeral tmpfs / and a self-contained erofs storeDisk: no host shares or daemons.
{ lib, ... }:
{
  system.stateVersion = lib.trivial.release;
  networking.hostName = "microvm-sandbox";

  microvm = {
    hypervisor = "qemu";
    vcpu = 4;
    mem = 4096; # MiB
    # SLiRP user networking needs no tap/bridge or firewall changes on the host.
    interfaces = [
      {
        type = "user";
        id = "mvm0";
        mac = "02:00:00:00:10:01";
      }
    ];
  };

  # DHCP on whichever predictable virtio NIC name the kernel assigns.
  systemd.network = {
    enable = true;
    networks."20-ethernet" = {
      matchConfig.Name = "en* eth*";
      networkConfig.DHCP = "ipv4";
    };
  };

  # Local serial console login only; add openssh + authorizedKeys for SSH.
  services.getty.autologinUser = "root";
}
