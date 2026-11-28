{ mkBool, ... }:
{
  options.features.emulators = {
    retroarch.enable = mkBool "enable RetroArch emulator" false;
    retroarch.full = mkBool "use retroarchFull with extended (unfree) cores" false;
    extra.enable = mkBool "enable Extra Emulators (PCSX2, DOSBox, etc.)" false;
  };
}
