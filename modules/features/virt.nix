{ mkBool, ... }:
{
  options.features.virt = {
    docker.enable = mkBool "enable docker/podman virtualization" false;
    libvirtd.enable = mkBool "enable libvirtd (KVM/QEMU) virtualization" false;
  };
}
