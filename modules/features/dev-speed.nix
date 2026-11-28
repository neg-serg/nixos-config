{ mkBool, ... }:
{
  # Development-speed mode: aggressively trim heavy features/inputs for faster
  # local iteration. Core-wide, so it has no domain directory of its own.
  options.features.devSpeed.enable = mkBool "enable dev-speed mode (trim heavy features for faster eval)" false;
}
