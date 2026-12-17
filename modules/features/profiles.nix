# Bundle profiles: `features.profiles` selects which `modules/profiles/<name>.nix`
# files set feature-flag defaults. Profiles are an unordered set: overlapping
# flags with different values are a Nix module conflict, not "later wins".
#
# Declared here so that every `features.*` option has exactly one home; the
# profiles domain only reads it. The option-profile family
# (`profiles.<name>.enable`) is a separate mechanism and lives next to what it
# configures.
{ lib, ... }:
{
  options.features.profiles = lib.mkOption {
    type = lib.types.listOf (
      lib.types.enum [
        "desktop"
        "gaming"
        "dev"
      ]
    );
    default = [ "desktop" ];
    description = ''
      List of enabled system profiles. Each profile sets a bundle of feature-flag defaults
      via mkDefault. Profiles are an unordered set: overlapping flags must agree, and hosts
      override the resulting values directly. Available: desktop, gaming, dev.
    '';
  };
}
