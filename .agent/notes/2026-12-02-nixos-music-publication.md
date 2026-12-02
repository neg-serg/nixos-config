# 2026-12-02 — nixos-music moved to GitHub

Status: published (`github:neg-serg/nixos-music`, head `fc44893`), the host input switched from
`git+file:` to `github:`, re-locked and verified. The host commit is `6d1fcc0c`; it changes
`flake.lock`, so the rollout watcher only reports it and the switch stays manual.

## What changed

| was                                                      | now                                                      |
| -------------------------------------------------------- | -------------------------------------------------------- |
| `git+file:///home/neg/src/nix/nixos-music` (`flake.nix`) | `github:neg-serg/nixos-music`                            |
| —                                                        | the repository's own pin bumped to the host's `113c6169` |
| —                                                        | `.github/workflows/ci.yml`: an evaluation-only job       |
| local-only checkout, no remote                           | `nixos-music` joins `just bump-own`'s routine list       |

## Decisions

- **The pin bump came first.** The repository's `flake.nix` claimed it copied the revision
  `/etc/nixos` runs but pinned `2786a2a`, a week behind; a standalone `nix build` there resolved
  against an older package set. `2eceeba` moves it to `113c6169`, the same change nixos-pkgs got in
  `1669870`.
- **CI evaluates, it does not build.** The flake's checks are the packages themselves — a
  SuperCollider build plus fourteen cmake plugins — which is hours on a cache-less runner.
  `nix eval` over every `drvPath` is about a minute and catches what a push can realistically break
  (a stale input, a renamed builder, a broken recipe).
- **Standalone and host builds differ, and that is fine.** All 39 `pkgs.music.*` derivations differ
  between the repository and the host, because the host's vendored `keyutils` patch (the blocked
  lore.kernel.org download replaced by a local file) reaches `krb5` → `curl` → the `fetchgit`-style
  source derivations of every quark. The source *outputs* are the same paths; only the build graphs
  differ. Nothing about the host changes with the move.

## Verification

- **39/39 host `drvPath`s identical.** Recorded with the `git+file:` input, re-locked to `github:`
  and compared again: no rebuild. The toplevel stayed
  `fkr4bql4g0nd3dlc9k50ri0n9cn5wa7c-nixos-system-trantor-26.11.20261129.113c616` through the switch.
- The new repository's CI job runs green (evaluation of all 39 packages).
- The live checkout `~/src/nix/nixos-music` now has `origin` and is pushed.

## Gaps to fix later

1. **`nix flake check` is not casual here.** It builds the whole stack; the flake says so itself
   ("Expect it to be slow"). The evaluation-only CI is the deliberate tradeoff, not an oversight.
1. **The host's `keyutils` patch makes the standalone graph differ.** A builder of this flake alone
   gets the same content at different store paths. If the lore.kernel.org download ever comes back,
   dropping the host patch would make the two agree.
1. **The plugin forks are still in the host.** `dsh-plugin-recall` and `dsh-plugin-vetting` live
   under `modules/user/nix-maid/apps/` on purpose (AGENTS says the host keeps the two third-party
   forks); they would be the next candidates if they ever want their own repositories.
