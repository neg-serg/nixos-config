{
  lib,
  mkBool,
  ...
}:
{
  options.features.hardware = {
    bluetooth.enable = mkBool "enable Bluetooth support" false;

    usbAutomount.enable = lib.mkEnableOption ''
      Enable udev-driven USB storage auto-mount via systemd service (mounts under /mnt/<label>).
    '';

    amdgpu = {
      rocm.enable = mkBool "enable AMDGPU ROCm support" false;
      ignoreCtxPrivileges = mkBool "allow high-priority GPU contexts without CAP_SYS_NICE (SteamVR async reprojection; weakens the amdgpu privilege check)" false;
    };
  };
}
