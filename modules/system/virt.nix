{
  pkgs,
  lib,
  config,
  ...
}:
let
  mainUser = config.lib.neg.mainUser;
in
{
  config = {
    environment.systemPackages = [
      pkgs.firecracker # KVM-backed microVM virtual machine monitor
    ];

    # No "docker" here: that group only exists while virtualisation.docker is
    # on, and its members are root through the socket (virt.nix keeps the
    # rootful podman socket off anyway). Usersystem membership is users.nix.
    users.users."${mainUser}".extraGroups = [
      "video"
      "render"
    ];

    virtualisation = {
      containers.enable = true;

      libvirtd = lib.mkIf (config.lib.neg.enabled "virt.libvirtd") {
        enable = true;
        firewallBackend = "nftables";
        qemu = {
          package = pkgs.qemu_kvm;
          runAsRoot = true;
          vhostUserPackages = [ pkgs.virtiofsd ];
          swtpm.enable = false;
        };
      };
    }
    // lib.optionalAttrs (config.lib.neg.enabled "virt.docker") {
      podman = {
        enable = true;
        # /run/docker.sock as a root-owned socket: any member of the `podman`
        # group is root through it, and the symlink bought nothing (the rootless
        # user socket is already enabled — `systemctl --user enable podman.socket`
        # is a no-op here). Point DOCKER_HOST at /run/user/$UID/podman/podman.sock
        # for tools that want the Docker API.
        dockerSocket.enable = lib.mkDefault false;
        # The `docker` CLI alias stays: it is just podman under another name.
        dockerCompat = lib.mkDefault true;
        defaultNetwork.settings.dns_enabled = true;
      };
      oci-containers.backend = "podman";
      docker = {
        enable = lib.mkDefault false;
        autoPrune = {
          enable = true;
          dates = "weekly";
          flags = [ "--all" ];
        };
      };
    };

    # Clear LoadCredentialEncrypted — TPM2 is disabled on this host,
    # so systemd can't set up encrypted credentials (no /dev/tpmrm0). The whole
    # services attrset is gated: setting systemd.services.libvirtd.<x> directly
    # would leave a stub unit file in every generation even with the feature off.
    systemd.services = lib.mkIf (config.lib.neg.enabled "virt.libvirtd") {
      libvirtd.serviceConfig.LoadCredentialEncrypted = lib.mkForce [ "" ];
    };
  };
}
