# 2026-12-02 — the aura extension and the lazytail recipe moved to their repositories

Status: both extracted, published and wired. The `wl` extraction earlier the same day is
`2026-12-02-wl-split.md`; this note covers the two candidates its audit named.

- `github:neg-serg/aurora` `a9f9fe66` — the Vicinae extension is packaged there now.
- `github:neg-serg/lazytail` `06fd2d5` — the fork owns its recipe and a flake.

## What moved out of this tree

| was here                                                              | now                                                                |
| --------------------------------------------------------------------- | ------------------------------------------------------------------ |
| `files/gui/vicinae-extensions/aura/` (4 files)                        | `vicinae/aura/` in the aurora repository                           |
| `packages/aura/default.nix`                                           | `vicinae/package.nix` there                                        |
| `packages/lazytail/default.nix` (69 lines of recipe plus its comment) | `package.nix` in the lazytail fork                                 |
| —                                                                     | `flake.nix` + `flake.lock` there, with a `build` and a `cli` check |

The host keeps the vicinae module (preferences, the `@neg/aura` provider, the extension symlink) and
every lazytail consumer: the package list in `modules/cli/tools.nix`, the MCP wiring in
`modules/user/nix-maid/cli/lazytail.nix` and the teardown shortcut. The names `pkgs.aura`,
`pkgs.lazytail` and the `rustSlim` wrap did not change.

## Decisions taken with the moves

- **The extension recipe is the repository's now**, the same shape as `wl-switcher`: sources under
  `vicinae/aura/`, a `stdenv` copy in `vicinae/package.nix`, and a `checks.vicinae` entry so
  `nix flake check` resolves it. `packages/overlays/gui.nix` calls
  `final.callPackage (inputs.aurora + "/vicinae/package.nix")`.
- **The aurora bump is the price of that move.** The host pinned `ecd5f6f`; the extension only
  exists from `a9f9fe66` on, so the input moved forward. That also pulls the two commits
  `origin/main` already had (`[tools] Check phone targets with the active rustc`,
  `[browse] Esc on the wall steps out to the artists`), and the player was rebuilt
  (`/nix/store/mqqsmm6n52i6l0lq3kz7a4ddy8y81k3s-aurora-0.7.0`). The alternative was a branch input
  and a second lock shape for one directory copy.
- **The push went from a clean clone, not the live checkout.** `~/src/nix/aurora` had two commits
  that were not pushed (`bf29a1eb`, `1d898a16`); they are untouched, so that checkout now needs a
  pull/rebase before it is pushed.
- **The lazytail source moved from the pinned `3ecf9ea` to the fork's `624d475`.** The six commits
  in between are upstream fixes, docs and CI housekeeping; `Cargo.lock` did not change, so the
  vendor hash carried over unchanged.
- **The version is the manifest's again.** The recipe used to carry `0.10.0-unstable-2026-11-03` as
  a literal because it was building a fork from outside; inside the fork the revision says which
  tree this is, and `lazytail --version` prints the manifest value.
- **`lazytail` left `rustTopNames`.** The name was listed there while the package was defined at the
  top level of `packages/overlay.nix` (the entry was never forced); the explicit `rustSlim` wrap
  stays, and the list now names only the chunk-defined packages.
- **`just bump-own` covers the fork.** `lazytail` joined the cheap-input list, so the weekly timer
  re-locks it like the other own repositories.

## Verification done that day

In the repositories: `nix build .#vicinae-aura` →
`/nix/store/wbkp3x2ny69y95mpgpbhfcahr5d1zf3x-vicinae-aura-0.1.0`, the flake evaluates
`checks = [ "build" "vicinae" ]`; `nix build .#default` in the fork →
`/nix/store/bb5m9sa62m87lsmij1hhc0p1fzxn3n0j-lazytail-0.10.0`, `lazytail --version` prints
`lazytail 0.10.0`, `nix flake check` green (`build` and `cli`).

Here: `pkgs.lazytail` → `/nix/store/j5lh855kz8zl42wpvqgj7128n9f192xs-lazytail-0.10.0` (the
`rustSlim` build), `pkgs.aura` → `/nix/store/4dkyzp2l2hlyh2jdd98vx4k4xgjiiwdy-vicinae-aura-0.1.0`,
the player as above, `just fmt`, `just lint`, `just check` and the toplevel build. Not switched: the
commit changes `flake.lock`, so the watcher reports it and the switch stays manual.

## Gaps to fix later

1. **`~/src/nix/aurora` is behind `origin/main`** with two local commits; pull/rebase before the
   next push from that checkout.
1. **No CI Nix job in either repository.** The aurora CI builds the player through the flake
   already; the lazytail fork's CI is upstream's cargo matrix, so `nix flake check` runs by hand.
1. **`lazytail`'s suite stays off in the build.** The recipe keeps `doCheck = false` for the
   wall-clock watcher tests; the flake check builds the package but does not run cargo test.
1. **`modules/user/nix-maid/gui/alkano-aio.nix` still fetches a 404 source.** The cursor theme's
   `neg-serg/Alkano-aio` repository is gone (`git ls-remote` and the authenticated API both 404);
   only the store copy keeps the build alive. Republish the archive (the `nixos-sources` release
   pattern) or repoint the recipe.
1. **Two extensions still have no owning repository.** `hyprwhspr` and `wallhaven` still live in
   `files/gui/vicinae-extensions/` because the account has no repository for their subjects.
