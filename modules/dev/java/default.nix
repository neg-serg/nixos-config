##
# Module: dev/java
# Purpose: Java/JVM development tooling (Apache Maven; it brings its own JDK)
# Feature flag: features.dev.java.enable
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.features.dev.java;
in
{
  config = lib.mkIf (config.lib.neg.enabled "dev.java") {
    environment.systemPackages = lib.optionals cfg.maven [ pkgs.maven ];
  };
}
