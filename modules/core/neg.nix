{
  lib,
  pkgs,
  neg,
  repoRoot,
  config,
  ...
}:
let
  # Primary (login) user name. `users.main` is declared by
  # modules/system/users.nix; keep the "neg" fallback for hosts that omit it.
  mainUser = config.users.main.name or "neg";

  # Effective passwd entry for the primary user (may be absent in trimmed
  # evals; each field below falls back individually).
  mainUserEntry = lib.attrByPath [ "users" "users" mainUser ] { } config;

  # Repo-root resolver (lib/neg-helpers.nix `rooted`): path / pathExists /
  # readFile / tree / find. Spread into lib.neg below, so
  # `config.lib.neg.path "files/x"` and `config.lib.neg.repo.find …` are the
  # same thing, and every call site outside a module context can build the very
  # same object from its own repoRoot.
  repo = neg.rooted repoRoot;
  featureRequires = import (repo.path "lib/feature-requires.nix") { inherit lib; };
in
{
  options.neg = {
    repoRoot = lib.mkOption {
      type = lib.types.path;
      # Path literal for the repo root, injected via specialArgs from
      # flake/nixos.nix (real path, not a string — string paths are not
      # tracked in derivation closures and can be garbage-collected).
      default = repoRoot;
      description = "Path to the root of the configuration repository.";
    };

  };

  config = {
    _module.args.mkBool = desc: default: (lib.mkEnableOption desc) // { inherit default; };

    # An option that is nothing but a type, a default and a description — the
    # shape of most non-boolean feature options (mkBool covers the flags).
    _module.args.mkOpt =
      type: default: description:
      lib.mkOption { inherit type default description; };

    # Expose helpers under config.lib.neg: the pure neg-helpers from
    # specialArgs (mkHomeFiles, importDir, ...) extended with helpers that
    # close over config. Domain modules extend lib.neg with their own
    # predicates (web in web/defaults.nix, wifiEnabled in system/net/wifi.nix).
    lib.neg =
      neg
      // repo
      // rec {
        # Primary user identity — single source for the preamble
        # (`user = config.users.main.name or "neg"` plus the attrByPath lookups
        # for home/group) that modules used to repeat.
        inherit mainUser;
        homeDir = mainUserEntry.home or "/home/${mainUser}";
        mainGroup = mainUserEntry.group or mainUser;

        # enabled "gui.qt" → features.gui.qt.enable plus every effective
        # enabling ancestor, requirements and blockers (lib/feature-requires.nix).
        # Raw flags stay user intent: a child may be true while its parent is
        # off, and effective checks still return false without mkForce.

        # Keep this a plain predicate used inside a value, e.g.
        # `config = lib.mkIf (config.lib.neg.enabled "x") { … }`. Do NOT add a
        # `gate = path: body: ...` applied at module top level: the module's shape
        # would then depend on `config`, evaluated before the config fixpoint
        # exists → infinite recursion (tried in the gate-adoption refactor).
        enabled = featureRequires.enabled config.features;

        # `repo.*` is spread in above from the top-level binding: repoRoot is a
        # real path, so `repo.path "files/x"` carries Nix path context and lands
        # in the closure. Never a plain string: strings are not tracked and can be
        # garbage-collected. The leading slash stays inside one operand.

        # Data index of files/ — the by-name alternative to string literals:
        # `config.lib.neg.files.mpv."hdr-auto-switch"` instead of
        # `path "files/mpv/hdr-auto-switch.lua"`, so a typo lists the real keys.
        # Lazily built: nothing walks files/ unless something reads this.
        files = repo.tree {
          dir = "files";
          extensions = "any";
        };

        # Per-user systemd unit helpers (lib/systemd-user.nix). The module closes
        # over `lib` only, so callers no longer import it themselves.
        systemdUser = neg.systemdUser lib;

        # On-demand launcher builder (lib/on-demand-app.nix). Closes over the
        # configured Nix, so callers stop repeating the import plus
        # `nix = config.nix.package`; `onDemand pkgs` returns the builder.
        onDemand =
          pkgs:
          import (repo.path "lib/on-demand-app.nix") {
            inherit pkgs;
            nix = config.nix.package;
          };

        # Root-side pin for an on-demand app that a *system* service runs
        # (lib/nix-app-pin.nix): resolves the user's staging root once and
        # re-pins it under the root-owned /var/lib/nix-apps-system, so the unit
        # never execs a path the main user can rewrite.
        onDemandPin =
          pkgs:
          import (repo.path "lib/nix-app-pin.nix") {
            inherit pkgs;
            nix = config.nix.package;
          };

        # PipeWire/JACK unit shapes (lib/jack-app.nix): the port watcher and the
        # pw-jack launcher, built on the same mkUserService as every other user
        # unit here. `pipewire` is the package the host actually runs, so a unit
        # never mixes pw-link with a server from another build.
        jackApp = neg.jackApp {
          inherit lib pkgs;
          pipewire = config.services.pipewire.package;
          mkUserService = systemdUser.mkUserService;
        };
      };
  };
}
