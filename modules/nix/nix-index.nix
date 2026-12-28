##
# Module: nix/nix-index
# Purpose: nix-locate and shell missing-command hints from a prebuilt small nix-index database
# (no nixindex timer, no .tack pin). Key flag: features.nix.nixIndex.enable.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Weekly nix-index-database snapshot (2026-11-29-110327), /bin-only variant.
  # Bump URL and hashes together from upstream generated.nix.
  dbHashes = {
    "x86_64-linux-small" = "sha256-bgt9I38TxvdTLctS5+1IeUlI91vhTfYeLGMvSCo+/FI=";
    "aarch64-linux-small" = "sha256-X4k1CKAGoICzLXHUnVT0mbdrv4auvtWIljGkF/ZL5tg=";
  };
  dbKey = "${pkgs.stdenv.hostPlatform.system}-small";
  nixIndexDatabase = pkgs.fetchurl {
    url = "https://github.com/nix-community/nix-index-database/releases/download/2026-11-29-110327/index-${dbKey}";
    hash = dbHashes.${dbKey};
  };
  databaseDirectory = pkgs.linkFarm "nix-index-database-small" { files = nixIndexDatabase; };

  # Wrap the unwrapped package like upstream nix-index-database does: nix-locate gets
  # NIX_INDEX_DATABASE, and command-not-found.sh must call the wrapped nix-locate.
  nixIndexWithDb = pkgs.symlinkJoin {
    name = "nix-index-with-small-db-${pkgs.nix-index-unwrapped.version}";
    paths = [ pkgs.nix-index-unwrapped ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/nix-locate \
        --set NIX_INDEX_DATABASE ${databaseDirectory}

      mkdir -p $out/etc/profile.d
      cd $out
      for script in etc/profile.d/command-not-found.*; do
        rm -f "$out/$script"
        substitute \
          "${pkgs.nix-index-unwrapped}/$script" \
          "$out/$script" \
          --replace-fail "${pkgs.nix-index-unwrapped}" "$out"
      done
    '';
    meta.mainProgram = "nix-locate";
  };
in
lib.mkIf (config.lib.neg.enabled "nix.nixIndex") {
  programs.nix-index = {
    enable = true;
    package = nixIndexWithDb;
  };

  # Mutually exclusive with programs.nix-index shell integration in nixpkgs.
  programs.command-not-found.enable = lib.mkDefault false;
}
