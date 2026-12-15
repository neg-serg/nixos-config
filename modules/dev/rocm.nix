# ROCm monitoring for the discrete Radeon (RX 9070 XT, gfx1201): `rocm-smi`
# reports clocks, power, temperature and VRAM.
#
# Local training keeps its stack in a pip venv built from the official ROCm
# wheels, so no torch enters the system closure.
{
  pkgs,
  lib,
  config,
  ...
}:
{
  config = lib.mkIf (config.lib.neg.enabled "dev.ai.rocm") {
    environment.systemPackages = [
      pkgs.rocmPackages.rocm-smi # ROCm System Management Interface
    ];
  };
}
