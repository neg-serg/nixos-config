# Overlay Pattern and Helpers

## Overview

- Entry: `packages/overlay.nix`
  - Loads overlays from
    `packages/overlays/{functions,tools,media,gui,dev,fix-tinycc,trim,vendored-sources,disable-checks}.nix`
  - Merges their attrsets and exposes a combined namespace under `pkgs.neg`
  - `disable-checks.nix` is merged last on purpose (its `overrideAttrs` resets prior overrides on
    the same package)
  - `flake/lib.nix` applies the external `neg-pkgs` overlay *after* this one, so anything both
    overlays define (several `pkgs.neg.*` entries) resolves to the neg-pkgs version. `python3-lto`
    and `buildFHSEnv` are not wrapped here at all: the final owners are neg-pkgs and the last
    overlay in `flake/lib.nix`.
- Structure is intentional and should be kept as:
  - functions.nix — shared helpers under pkgs.neg.functions
  - tools.nix — CLI/desktop helpers under pkgs.neg.\*
  - media.nix — audio/video tools under pkgs.neg.\*
  - dev.nix — development/toolchain tweaks and scoped overrides
  - vendored-sources.nix — overrides for region-blocked/unreachable upstream fetches, using pinned
    `neg-serg/nixos-sources` release assets and the tracked patches under `files/patches` (the
    vendored-tarball note lives there)

## Helpers (`pkgs.neg.functions`)

- callPkg path extraArgs
  - `prev.callPackage path extraArgs`, injecting `inputs` and `paths` automatically when the package
    declares those arguments (sniffed with `builtins.functionArgs`).
  - Alias it once per overlay (`callPkg = final.neg.functions.callPkg;`) instead of redefining it.
- paths — the repo-root resolver (`lib/neg-helpers.nix`, built once in `overlay.nix`), also exported
  as `pkgs.neg.functions.paths` for a package that wants it without declaring the formal.
- mkCraftApp — re-exported from `github:neg-serg/nixos-pkgs` (`lib/mkCraftApp.nix`), because the
  three ArtCraft apps live there and call `neg.functions.mkCraftApp` against this overlay's
  functions.

Removed on purpose: `mkMeta` (nixos-pkgs carries its own copy for the moved recipes, and the host
has no recipe left that uses it), `mkVicinaeExtension` (the extensions moved to
`github:neg-serg/vicinae-extensions` and own their recipes), and `pkg` (the name → `packages/<name>`
lookup; it had no call sites once the recipes moved out). The older `overridePyScope`,
`overrideScopeFor`, `withOverrideAttrs`, `overrideRustCrates`, `overrideGoModule`, `withAutoreconf`
and `withCMakePolicyFloor` went the same way in the 2026-09-15 audit — use
`prev.<set>.overrideScope` / `drv.overrideAttrs` directly.

## Usage examples

1. Add a package that needs the flake inputs — the recipe lives outside this tree, so the entry
   points at it:

   ```nix
   # packages/overlays/tools.nix
   { inputs, ... }:
   final: prev:
   let
     callPkg = final.neg.functions.callPkg;
   in
   {
     neg = {
       mystat = callPkg (inputs.rust-pkgs + "/mystat/package.nix") { }; # CLI that reads inputs.<name>
     };
   }
   ```

1. Override a scoped package set (no helper needed):

   ```nix
   _final: prev: {
     python3Packages = prev.python3Packages.overrideScope (self: super: {
       ncclient = super.ncclient.overrideAttrs (_: { src = prev.fetchFromGitHub { /* ... */ }; });
     });
   }
   ```

## Conventions

- Keep domain-specific packages in tools.nix / media.nix / dev.nix.
- Put only reusable helpers into functions.nix.
- When overriding scoped sets (e.g., python3Packages), use `overrideScope` and merge the result with
  `//`.
- Expose custom packages under pkgs.neg to avoid name clashes with upstream.

## Validation tips

- nix flake check -L (project root) to ensure overlays evaluate.
- nix repl or nix eval can be used to inspect pkgs.neg.\* derivations.
