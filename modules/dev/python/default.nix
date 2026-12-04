{ neg, ... }:
{
  # nixpkgs.config.packageOverrides moved to overlays/default.nix
  # python3-lto defined there as well
  imports = neg.importDir { dir = ./.; };
}
