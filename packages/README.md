# Packages

Host-bound recipes and the overlays that assemble this host's package set.

## Structure

| Path             | Purpose                                                                                                                  |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `overlay.nix`    | Main overlay: merges the domain overlays, applies `rustSlim` and the host-wide package fixes                             |
| `overlays/`      | One file per domain (`functions`, `tools`, `media`, `dev`, `gui`) plus this host's patches and vendored-source overrides |
| `local-bin/`     | User scripts for `~/.local/bin`                                                                                          |
| `flake/`         | Flake outputs for the on-demand packages (`nix build .#<name>`)                                                          |
| `renoise-redux/` | The one package recipe left here: it needs the licensed Renoise installers through a local `path:` input                 |

## Ownership

Most recipes are not here any more. A third-party fetch-and-wrap recipe lives in
`github:neg-serg/nixos-pkgs`; own code lives in its own repository (`rust-pkgs`, `aurora`,
`aurora-plugins`, `dsh-app`, `dsh-plugins`, `genlc`, `lazytail`, `llm-proxy`, `music-ai-libs`,
`nightjob`, `nix-optimized`, `nixos-music`, `rsmetrx`, `sing-box-proxy`, `telegram-notify`,
`tgchat-rs`, `tint`, `vicinae-extensions`, `wl`). `packages/AGENTS.md` names each move and why it
happened.

What stays: a recipe that needs this host's files or a machine-local input, the host-wide fixes in
`overlays/` (including the patches for packages this tree pins itself), and `local-bin/`.

## Usage

Packages are available via `pkgs.<name>` or `pkgs.neg.<name>`:

```nix
environment.systemPackages = [ pkgs.swayimg ];
```

## Adding Packages

1. Decide the owner first. A third-party tool goes to `github:neg-serg/nixos-pkgs`, own code to its
   own repository or an existing one, and only a recipe that needs this host's files or a local
   input stays here.
1. If it stays: create `packages/<name>/default.nix`, wire it through the domain overlay
   (`packages/overlays/<domain>.nix`) with `callPkg`, and reference it as `pkgs.<name>` or
   `pkgs.neg.<name>`.

## Referencing repo files

A package never counts `../..` levels: declare `paths` as a formal and the shared
`neg.functions.callPkg` fills it in (same sniffing as `inputs`) — or pass it explicitly
(`prev.callPackage ../vstplugin { inherit paths; }`). The value is the repo-root resolver from
`lib/neg-helpers.nix`, built once in `overlay.nix`.

```nix
{
  stdenv,
  paths,
}:
stdenv.mkDerivation {
  src = paths.path "files/sources/foo-1.0.tar.gz";
}
```

`paths` also answers by name — `paths.tree { dir = "files"; extensions = "any"; }` — and
`paths.find "files" "foo-1.0"` resolves a short name. Patch files that live beside the overlays use
`paths.path "packages/<file>"`.

The SuperCollider live-coding stack (UGen plugins, sclang quarks, Dirt-Samples, VST hosting) is not
packaged here any more: it lives in `github:neg-serg/nixos-music` and arrives as the `nixos-music`
flake input, reachable as `pkgs.music.<name>`.
