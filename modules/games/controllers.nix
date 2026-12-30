{ pkgs, ... }:
{
  environment.systemPackages = [
    pkgs.dualsensectl # tool for controlling DualSense controllers
  ];
}
