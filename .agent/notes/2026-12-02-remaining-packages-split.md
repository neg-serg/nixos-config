# 2026-12-02 — the last four recipes and the Vicinae extensions moved out

Status: extracted, published, re-locked and verified. Two repositories took the six names the
earlier waves left behind; `renoise-redux` is the only package recipe still in this tree.

- `github:neg-serg/nixos-pkgs` `602f7cc` — `elio`, `oaa-cli`, `omniroute`, `waylandar`.
- `github:neg-serg/vicinae-extensions` `7055566` (new, public) — `hyprwhspr`, `wallhaven`.

The host commit is `956d54ab`; it changes `flake.lock`, so the rollout watcher only reports it and
the switch stays manual.

## What moved out of this tree

| was here                                              | now                                                                                      |
| ----------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `packages/elio/default.nix`                           | `packages/elio/` in nixos-pkgs; top-level `elio` with the same `rustSlim` wrap           |
| `packages/oaa-cli/default.nix`                        | `packages/oaa-cli/` there; top-level `oaa`                                               |
| `packages/omniroute/default.nix` + its SWC patch      | `packages/omniroute/` there; `neg.omniroute`                                             |
| `packages/waylandar/default.nix` + `install.sh`       | `packages/waylandar/` there; top-level `waylandar`, plus its own `waylandar` flake input |
| `packages/{hyprwhspr,wallhaven}/default.nix`          | `hyprwhspr.nix` / `wallhaven.nix` in vicinae-extensions                                  |
| `files/gui/vicinae-extensions/{hyprwhspr,wallhaven}/` | `hyprwhspr/`, `wallhaven/` there                                                         |
| `packages/lib/mkMeta.nix`                             | gone; `github:neg-serg/nixos-pkgs` already carried `lib/mkMeta.nix`                      |
| `packages/lib/mkVicinaeExtension.nix`                 | gone with its last two consumers; the recipes are self-contained                         |

Host glue that stays: `pkgs.elio` (`modules/cli/tools.nix`), `pkgs.oaa` and `pkgs.neg.omniroute`
(the flake's custom packages), `pkgs.waylandar` (`modules/user/waylandar.nix`), `pkgs.hyprwhspr` /
`pkgs.wallhaven` (`modules/user/nix-maid/apps/vicinae.nix`: the package list and the symlinks into
`~/.local/share/vicinae/extensions/`) and `modules/user/session/hyprwhspr.nix`.

## Decisions taken with the moves

- **`waylandar`'s source pin became an input of nixos-pkgs.** The recipe reads `inputs.waylandar` as
  its source, so the repository declares `github:samjoshuadud/waylandar/b46d5c3` with
  `nixpkgs.follows`, and the host adds `inputs.neg-pkgs.inputs.waylandar.follows = "waylandar"`. One
  source pin, and the same derivation the host built before (verified below).
- **The extension builder did not survive.** `mkVicinaeExtension` existed to hide the
  `files/gui/vicinae-extensions/<dir>` + `paths` plumbing from the four recipes; with the sources
  beside their recipes there is nothing to plumb, so each extension owns a plain
  `stdenv.mkDerivation` of ~25 lines. `renoise-redux` is the only local package left, so the
  `lib.mkMeta` extension disappeared with the other `meta` users in this tree.
- **The new repository pins the host's nixpkgs revision, not a lock node.** The first attempt used
  `c5688f72`, the node literally named `nixpkgs` in this flake's lock — that is another flake's pin;
  this host's `nixpkgs` input is `113c6169`. The two differ (bash 5.3p15 vs 5.3p20) and the
  `drvPath`s did not match until the pin was corrected.
- **`git add -N` before evaluating nixos-pkgs.** Untracked recipes are invisible to the flake
  source, and the evaluation fails on the missing directory rather than on the recipe.
- **`vicinae-extensions` joined `just bump-own`'s routine list**, so the weekly timer re-locks it
  like the other own repositories.

## Verification done that day

`drvPath`s recorded before the move and compared after it: **all six identical**, so nothing
rebuilt.

| name        | drvPath                                                                   |
| ----------- | ------------------------------------------------------------------------- |
| `elio`      | `/nix/store/pgjs851vld37ci9bzzwxyf8hblbavbpp-elio-1.14.0.drv`             |
| `oaa`       | `/nix/store/m2jya1pqdshpzgn29lpn7anb1yfy8xkw-oaa-cli-0.16.0.drv`          |
| `omniroute` | `/nix/store/52rlwn34kqifvpj0sazqkaj41fjl9714-omniroute-3.8.54.drv`        |
| `waylandar` | `/nix/store/msk9aif1jrf0qd5r2p3ncn8dbzs0q8mm-waylandar-1.0.0.drv`         |
| `wallhaven` | `/nix/store/j8r6w1q3xz7dvd50vdrxsqnp22czlymh-vicinae-wallhaven-0.1.0.drv` |
| `hyprwhspr` | `/nix/store/a8j679vfqhs66ignfs2j6yqy397sxnyx-vicinae-hyprwhspr-0.1.0.drv` |

In nixos-pkgs: every `packages.nix` entry evaluates (78 of them), `nix flake check -L` green. The
`wsp`/`oaa`/`omniroute` recipes are evaluated against the repository's own, older pin — that is
fine, the host builds them against its own.

In vicinae-extensions: both extensions build, `nix flake check -L` green (the `layout` check), and
the outputs are the store paths the running system already links
(`756glncr…-vicinae-hyprwhspr-0.1.0`, `asic96av…-vicinae-wallhaven-0.1.0`).

Here: `just fmt`, `just lint` (17/17), `just check` green, and the toplevel built from the new lock.
The toplevel differs from the one HEAD builds (`1z3b6rh…` running) by exactly one closure entry:
nix-maid's `files` derivation is 18.6 KiB smaller, because it copies the whole `files/` tree and
`files/gui/vicinae-extensions/` left it. Nothing read that copy — the launcher loads the extensions
through the `pkgs.wallhaven` / `pkgs.hyprwhspr` symlinks — so this is a size win, not a behaviour
change. Not switched: a `flake.lock` change is reported by the rollout watcher, never auto-deployed.

## Gaps to fix later

1. **nixos-pkgs still pins an older nixpkgs** (`2786a2a72088…`) while the comment in its `flake.nix`
   and the README claim it matches this host. Standalone builds there use the older pin; the host is
   unaffected because it follows its own. Bumping it is a separate change with its own evaluation of
   all 78 entries.
1. **`vicinae-extensions` has no CI.** `nix flake check` runs by hand; there is no workflow like
   nixos-pkgs' that evaluates the packages on push.
1. **The extensions have no behavioural test.** The `layout` check asserts the manifest and the
   entry file exist; nothing exercises the CommonJS against a launcher.
1. **`renoise-redux` is deliberately still here** — it needs the licensed installers through the
   local `renoise-src` `path:` input, the same reason `renoise` stays in
   `packages/overlays/vendored-sources.nix`. Extracting it would put a machine-local input into a
   public repository.

## Follow-up (same day, later)

- **The nixpkgs pin was bumped.** nixos-pkgs `1669870` moves it from `2786a2a` to the host's
  `113c6169` and says in the comment how the two move together (lock there, `just bump-own` here).
  All 78 entries still evaluate and `nix flake check` is green; CI passed. The host re-locked to
  `1669870` (`439164bd`) and all six `drvPath`s stayed identical.
- **`vicinae-extensions` has CI and a real check.** The `layout` check became `manifest`: it reads
  each manifest with `jq`, requires `name`, `commands` and the `@vicinae/api` dependency, and walks
  the declared commands asserting `<command>.js` exists — verified red by moving `search.js` aside
  (the check failed with the declared name and the missing file) and green after restoring it. The
  workflow builds both extensions and runs `nix flake check` on push; CI passed.
- **The Alkano-aio cursor theme builds from scratch again.** Its upstream repository is gone (404
  for `v0.0.1`), so only a store copy kept the build alive. The tree is republished as
  `Alkano-aio-0.0.1.tar.gz` in the `nixos-sources` `v1` release and
  `modules/user/nix-maid/gui/alkano-aio.nix` fetches that (`fetchurl` plus an explicit
  `sourceRoot`); the toplevel rebuilds the theme from it and the output still ships `manifest.hl`
  and the hyprcursor set.
