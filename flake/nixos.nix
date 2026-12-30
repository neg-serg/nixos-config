{
  inputs,
  nixpkgs,
  self,
  pkgs,
  filteredSource,
  ...
}:
let
  inherit (nixpkgs) lib;
  hostsDir = ../hosts;

  # A host is a directory under hosts/ carrying a host.nix descriptor. The
  # descriptor supplies eval inputs (locale, timeZone, excludedDomains, riskyPaths)
  # so the flake and modules/ hold no host names.
  hostDirs = builtins.attrNames (
    lib.filterAttrs (
      name: type: type == "directory" && builtins.pathExists (hostsDir + "/${name}/default.nix")
    ) (builtins.readDir hostsDir)
  );
  hostNames = builtins.filter (name: builtins.pathExists (hostsDir + "/${name}/host.nix")) hostDirs;
  missingHost = builtins.filter (name: !(builtins.elem name hostNames)) hostDirs;

  hostDefaults = {
    locale = "en_US.UTF-8";
    timeZone = "Europe/Moscow";
    excludedDomains = [ ];
    riskyPaths = [ ];
  };

  readHost = name: hostDefaults // import (hostsDir + "/${name}/host.nix");

  commonModules = [
    ../init.nix
    inputs.determinate.nixosModules.default
    inputs.sops-nix.nixosModules.sops
    inputs.pleamar-config.nixosModules.default
    # Aura diary: the application input carries the unit and its fixed origin.
    inputs.emotion-diary.nixosModules.default
    # Interview coach: the app repo carries its web unit, Caddy vhost and scratchpad rules.
    inputs.interview-coach.nixosModules.default
    ../modules/system/disabled-modules.nix
  ];

  # -------------------------------------------------------------------------
  # Domain filter — enables parallel eval by skipping unused module domains.
  # Each domain maps to a subdirectory under modules/. The filter
  # `domainFilter :: string -> bool` is passed via specialArgs to every module.
  # modules/default.nix uses it to conditionally import domain aggregators.
  # -------------------------------------------------------------------------

  # One domain = one directory under modules/ with a default.nix; the walk is
  # modules/default.nix's importDir. Read the list from the tree instead of
  # keeping it by hand: a new directory that nobody added to a hand-written list
  # would simply not be imported, and the module system reports that as a
  # missing option only when something references it (never, for a dead domain).
  allDomains = builtins.attrNames (
    lib.filterAttrs (
      name: type: type == "directory" && builtins.pathExists (../modules + "/${name}/default.nix")
    ) (builtins.readDir ../modules)
  );

  # A host may drop domains by name; requiredDomains are always kept.
  hostDomains = host: builtins.filter (d: !(builtins.elem d host.excludedDomains)) allDomains;

  # Domains no filter may drop. `features` declares the flags every domain reads
  # (`config.features.*`), and `core` defines `lib.neg` itself; without them the
  # eval fails far from the host that asked for a restrictive filter. Keeping
  # them out of the filter makes a headless-host filter safe by construction.
  requiredDomains = [
    "core"
    "features"
  ];

  mkDomainFilter = domains: name: builtins.elem name requiredDomains || builtins.elem name domains;

  # SpecialArgs take the host descriptor; missing fields fall back to
  # hostDefaults so checks can eval a module subset without a host directory.
  mkSpecialArgs =
    host:
    let
      hostConfig = hostDefaults // host;
    in
    {
      inherit (hostConfig) locale timeZone;
      inherit
        self
        inputs
        filteredSource
        ;
      # Host descriptor for host glue (rollout riskyPaths and the like).
      inherit hostConfig;
      # Repo root as a real path literal (not a string): used by
      # config.lib.neg.path to copy individual repo files into the store with
      # proper closure dependencies.
      repoRoot = ../.;

      domainFilter = mkDomainFilter (hostDomains hostConfig);
      opts = import (self + "/lib/opts.nix") { inherit lib; };

      # Structural helpers — single source: lib/neg-helpers.nix
      # (also imported by flake/checks/ instead of stubs).
      neg = import (self + "/lib/neg-helpers.nix");
    };

  mkHost =
    name:
    let
      host = readHost name;
    in
    lib.nixosSystem {
      inherit pkgs;
      specialArgs = mkSpecialArgs host;
      modules = commonModules ++ [ (import (hostsDir + "/${name}")) ];
    };

in
{
  # Explicit contract: `configurations` is the pure machine set (flake-schemas
  # friendly); test-only configurations are not exported.
  configurations =
    if missingHost != [ ] then
      throw "hosts without a host.nix descriptor: ${lib.concatStringsSep ", " missingHost}"
    else
      builtins.listToAttrs (
        map (name: {
          inherit name;
          value = mkHost name;
        }) hostNames
      );
  # `mkSpecialArgs` is exported so flake/checks/ builds its evalModules stub
  # from the same arguments the real hosts use (it takes a host attrset, `{ }`
  # falls back to hostDefaults).
  inherit mkSpecialArgs;
}
