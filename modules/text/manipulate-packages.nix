##
# Module: text/manipulate-packages
# Purpose: Provide JSON/HTML/YAML manipulation CLIs system-wide.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "text.manipulate";
  packages = [
    pkgs.jq # JSON processor
    pkgs.yq-go # YAML processor
  ];
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = lib.mkAfter packages;
  };
}
