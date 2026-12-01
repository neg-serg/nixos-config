______________________________________________________________________

## description: Create a new NixOS module

# Add Module

## Steps

1. Pick the owning domain under `modules/<domain>/`. A domain's `default.nix`
   auto-imports sibling `.nix` files and module subdirectories that carry their
   own `default.nix` via `neg.importDir`; there is no central module registry.

1. Add the module as either:

   - a flat file: `modules/<domain>/my-module.nix`;
   - a module subdirectory: `modules/<domain>/my-module/default.nix`.

   Do not add `imports = [ ./modules.nix ];` and do not edit an aggregate import
   list for a normal module.

   ```nix
   # modules/my-domain/my-module.nix
   { pkgs, ... }:
   {
     environment.systemPackages = [
       pkgs.some-package # short role comment
     ];
   }
   ```

1. If the module is optional, declare its flag in
   `modules/features/<domain>.nix` and gate the module body with the same
   `config.lib.neg.enabled` path. See `modules/AGENTS.md` and
   `modules/README.md`.

1. A new top-level domain is a directory with a `default.nix` aggregator modeled
   on `modules/cli/default.nix`; the domain list is derived from the tree in
   `flake/nixos.nix`. Do not maintain a second hand-written domain list.

1. Document behavior where it lives: module header comments and `mkOption`
   descriptions. README and `.agent/workflows/` must remain consistent with
   `AGENTS.md`.

## Module Structure

```
modules/<domain>/
├── default.nix      # domain aggregator; auto-imports this tree
├── my-module.nix    # flat module
└── my-module/
    └── default.nix  # module subdirectory
```

Data directories without `default.nix` are skipped by the importer. Do not add
`modules.nix` registration; feature flags live in `modules/features/`.

## Naming Conventions

- Lowercase directory names
- Use hyphens for multi-word names
- A module subdirectory uses its own `default.nix` as the entry point
