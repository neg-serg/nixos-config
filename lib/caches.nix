{
  # Trusted-public-keys for modules/nix/settings.nix (nix.settings) and the
  # nix-daemon / root NIX_CONFIG overrides. Only cache.nixos.org and nix-community
  # are trusted; FlakeHub platform keys (shared across third-party CI caches)
  # are deliberately absent because substituters is cache.nixos.org only.

  trusted-public-keys = [
    # Official NixOS cache
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    # nix-community public cache
    "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
  ];
}
