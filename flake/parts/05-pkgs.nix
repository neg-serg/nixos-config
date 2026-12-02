{ config, lib, ... }:
{
  options.neg.pkgsBySystem = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.raw;
    description = ''
      One nixpkgs instance with the repo overlays per system. Both the
      perSystem outputs and nixosConfigurations read this map, so the flake
      evaluates a single fixpoint per system instead of one per consumer
      (a second `import nixpkgs` costs a full overlay evaluation).
    '';
  };

  config = {
    neg.pkgsBySystem = lib.genAttrs config.systems (system: config.neg.lib.mkPkgs system);

    # flake-parts sets a legacyPackages default via mkOptionDefault; this
    # definition wins and is shared by every perSystem module.
    perSystem = { system, ... }: {
      _module.args.pkgs = config.neg.pkgsBySystem.${system};
    };
  };
}
