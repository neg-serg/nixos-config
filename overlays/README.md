# Host package set

The overlays that assemble this host's package set: domain fixes, the `pkgs.neg` namespace, slimming
and the source pins. The machine-local `~/.local/bin` launchers live next to their renderer in
`modules/user/nix-maid/cli/local-bin/`.

## Structure

| Path                                                     | Purpose                                                                            |
| -------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `default.nix`                                            | Entry: imports the domain files, builds `pkgs.neg`, applies `rustSlim` and `paths` |
| `functions.nix`                                          | Shared helpers under `pkgs.neg.functions` (`callPkg`, `paths`, `mkCraftApp`)       |
| `tools.nix`, `media.nix`, `dev.nix`, `gui.nix`           | Domain overlays: host-wide fixes and the input recipes they wire                   |
| `trim.nix`, `disable-checks.nix`, `vendored-sources.nix` | Size, check and source workarounds for this host                                   |

Flake outputs for the on-demand packages (`nix build .#<name>`) are composed in
`flake/packages.nix`, next to the rest of the flake output layer.

## Overlay order

- Entry: `overlays/default.nix`; it imports every domain file in this directory and merges their
  attrsets under `pkgs.neg`.
- `disable-checks.nix` is merged last on purpose: its `overrideAttrs` resets prior overrides on the
  same package.
- `flake/lib.nix` applies the `rust-pkgs` overlay *before* this one, so every crate arrives as
  `final.rustPkgs.<crate>` built against this package set; `neg` mirrors that set with `lib.slim`
  applied and no second crate list.
- `flake/lib.nix` applies the external `neg-pkgs` overlay *after* this one, so anything both
  overlays define (several `pkgs.neg.*` entries) resolves to the `neg-pkgs` version. `python3-lto`
  and `buildFHSEnv` are not wrapped here at all: the final owners are `neg-pkgs` and the last
  overlay in `flake/lib.nix`.

## Ownership

No package recipe lives here. A third-party fetch-and-wrap recipe lives in
`github:neg-serg/nixos-pkgs`; own code lives in its own repository (`rust-pkgs`, `aurora`,
`aurora-plugins`, `dsh-app`, `dsh-plugins`, `genlc`, `lazytail`, `llm-proxy`, `music-stack`,
`nix-optimized`, `nixos-music`, `rsmetrx`, `sing-box-proxy`, `telegram-notify`, `tgchat-rs`, `tint`,
`vicinae-extensions`, `wl`, `zsnap`). `overlays/AGENTS.md` maps each moved package set to its owner.

What stays: the host-wide fixes in `overlays/` (including the patches for packages this tree pins
itself). Recipes needing a machine-local input live in their owning repository and receive it at the
call site: `renoise-redux` in `nixos-music` gets `renoiseSrc`, and `pkgs.neg.gcr-prompter-egui` from
`nixos-pkgs` gets the host `pinentryEgui` via `.override`.

## Usage

Packages are available via `pkgs.<name>` or `pkgs.neg.<name>`:

```nix
environment.systemPackages = [ pkgs.swayimg ];
```

## Helpers (`pkgs.neg.functions`)

- `callPkg path extraArgs` — `prev.callPackage path extraArgs`, injecting `inputs` and `paths`
  automatically when the package declares those arguments (sniffed with `builtins.functionArgs`).
  Alias it once per overlay (`callPkg = final.neg.functions.callPkg;`) instead of redefining it.
- `paths` — the repo-root resolver (`lib/neg-helpers.nix`, built once in `default.nix`), also
  exported as `pkgs.neg.functions.paths` for a package that wants it without declaring the formal.
- `mkCraftApp` — re-exported from `github:neg-serg/nixos-pkgs` (`lib/mkCraftApp.nix`), because the
  three ArtCraft apps live there and call `neg.functions.mkCraftApp` against this overlay's
  functions.

Removed on purpose: `mkMeta` (nixos-pkgs carries its own copy for the moved recipes, and the host
has no recipe left that uses it), `mkVicinaeExtension` (the extensions moved to
`github:neg-serg/vicinae-extensions` and own their recipes), and `pkg` (the name → recipe lookup; it
had no call sites once the recipes moved out). The older `overridePyScope`, `overrideScopeFor`,
`withOverrideAttrs`, `overrideRustCrates`, `overrideGoModule`, `withAutoreconf` and
`withCMakePolicyFloor` went the same way in the 2026-09-15 audit — use `prev.<set>.overrideScope` /
`drv.overrideAttrs` directly.

## Adding packages

1. Decide the owner first. A third-party tool goes to `github:neg-serg/nixos-pkgs`, own code to its
   own repository or an existing one, and only a host-wide fix goes into `overlays/`.
1. Wire the recipe through the domain overlay (`overlays/<domain>.nix`) with `callPkg` and reference
   it as `pkgs.<name>` or `pkgs.neg.<name>`. A recipe that needs a machine-local input stays in its
   owning repository and receives that input at the call site, as `renoise-redux` does. A
   `rust-pkgs` crate needs no entry here: it already arrives as `pkgs.rustPkgs.<crate>`.

```nix
# overlays/tools.nix
{ inputs, ... }:
final: prev:
let
  callPkg = final.neg.functions.callPkg;
in
{
  neg = {
    mystat = callPkg (inputs.music-stack + "/libs/package.nix") { }; # payload that reads inputs.<name>
  };
}
```

Keep domain-specific packages in `tools.nix` / `media.nix` / `dev.nix`, put only reusable helpers
into `functions.nix`, and expose custom packages under `pkgs.neg` to avoid name clashes with
upstream.

## Overriding a scoped package set

Use `overrideScope` and merge the result with `//`; no helper is needed:

```nix
_final: prev: {
  python3Packages = prev.python3Packages.overrideScope (self: super: {
    ncclient = super.ncclient.overrideAttrs (_: { src = prev.fetchFromGitHub { /* ... */ }; });
  });
}
```

## Referencing repo files

A file here never counts `../..` levels: declare `paths` as a formal and the shared
`neg.functions.callPkg` fills it in (same sniffing as `inputs`) — or pass it explicitly
(`prev.callPackage (inputs.neg-pkgs + "/packages/foo") { inherit paths; }`). The value is the
repo-root resolver from `lib/neg-helpers.nix`, built once in `default.nix`.

```nix
{
  stdenv,
  paths,
}:
stdenv.mkDerivation {
  src = paths.path "files/patches/foo-1.0.patch";
}
```

`paths` also answers by name — `paths.tree { dir = "files"; extensions = "any"; }` — and
`paths.find "files" "foo-1.0"` resolves a short name. Every tracked file this tree pins (patches,
config blobs) is reached that way; no file spells `../../`.

The SuperCollider live-coding stack (UGen plugins, sclang quarks, Dirt-Samples, VST hosting) is not
packaged here any more: it lives in `github:neg-serg/nixos-music` and arrives as the `nixos-music`
flake input, reachable as `pkgs.music.<name>`.

## Validation

- `just check` (`nix flake check -L`) evaluates every overlay and every flake package.
- `nix eval --raw .#<name>.drvPath` (or `nix repl`) inspects one derivation.
