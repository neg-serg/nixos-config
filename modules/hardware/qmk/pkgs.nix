{ pkgs, config, ... }:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  environment.systemPackages = [
    (onDemand {
      name = "Vial";
      attr = "vial";
    }) # Vial GUI configurator for Vial-compatible QMK keyboards (KLOR)
    (pkgs.makeDesktopItem {
      name = "Vial";
      desktopName = "Vial";
      exec = "Vial";
      icon = "vial";
      categories = [ "Settings" ];
    })
  ];
}
