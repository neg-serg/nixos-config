# Package-only AWS Emulator installation from the dedicated nix-aws-emulator flake.
# Do not import its NixOS module here: enabling this flag must not start a listener.
# The wrapper repackages AWS's prebuilt .deb and disables telemetry by default.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "dev.awsEmulator";
  system = pkgs.stdenv.hostPlatform.system;

  # The wrapper pin expects 1.0.583, but AWS's mutable `latest` archives now
  # contain 1.0.828-1. Both architectures' signatures were verified against the
  # wrapper's pinned AWS key (98BCF336A3BE53B734E967C52E5BF49BD940F624).
  # Drop this override once the wrapper catches up with the upstream release.
  sources = {
    x86_64-linux = {
      url = "https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator_amd64.deb";
      hash = "sha256-rbQwna7blppee9Y/GUd/QVGUrCF9t+MOxUm22Pn10U0=";
    };
    aarch64-linux = {
      url = "https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator_arm64.deb";
      hash = "sha256-EK1UO0UujIm+Fcv/RvIoBdcVsE0yKnYGpcI+Kcjk2Hg=";
    };
  };
  awsEmulator = inputs.aws-emulator.packages.${system}.aws-emulator.overrideAttrs (old: {
    version = "1.0.828";
    src = pkgs.fetchurl { inherit (sources.${system}) url hash; };
    meta = old.meta // {
      changelog = "https://github.com/aws/aws-emulator/releases/tag/v1.0.828";
    };
  });
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      awsEmulator # local AWS API endpoint for development and testing
    ];
  };
}
