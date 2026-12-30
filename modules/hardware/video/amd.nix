{
  pkgs,
  lib,
  ...
}:
{
  config = lib.mkMerge [
    {
      hardware = {
        graphics = {
          enable = true;
        };
      };
      environment = {
        variables.AMD_VULKAN_ICD = "RADV";
        systemPackages = [
          pkgs.libva-utils # vainfo, encode/decode probing
          pkgs.amdgpu_top # TUI AMD GPU usage monitor (GTK-free replacement for lact)
          pkgs.nvtopPackages.amd # GPU monitor (AMD)
          pkgs.vulkan-tools # vulkaninfo etc.
        ];
      };
    }
  ];
}
