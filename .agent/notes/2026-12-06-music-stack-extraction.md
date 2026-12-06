# 2026-12-06 — the music operations moved to github:neg-serg/music-stack

Status: extracted, published, wired. The host commit keeps the wiring and drops 2249 lines from
`scripts/dev`.

Repository: <https://github.com/neg-serg/music-stack> (public, branch `main`, head `ed3cf9a`). Live
checkout: `~/src/nix/music-stack`. It existed locally since 2026-12-04 with the environment map, the
per-tool `envs/` recipes and `status.sh`; it had no remote before this move.

## What moved out of this tree

| was here                                                                | now                                                                                                                    |
| ----------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `scripts/dev/music-ai-rocm.sh`                                          | `scripts/music-ai-rocm.sh`                                                                                             |
| `scripts/dev/music-ai-status.sh`                                        | `scripts/music-ai-status.sh`                                                                                           |
| `scripts/dev/music-refresh.sh`                                          | `scripts/music-refresh.sh`                                                                                             |
| `scripts/dev/music-mtg-setup.sh`                                        | `scripts/music-mtg-setup.sh`                                                                                           |
| `scripts/dev/music-mtg-models.sh`                                       | `scripts/music-mtg-models.sh`                                                                                          |
| `scripts/dev/moss-music-setup.sh`                                       | `scripts/moss-music-setup.sh`                                                                                          |
| `scripts/dev/audio-cpp-models.sh`                                       | `scripts/audio-cpp-models.sh`                                                                                          |
| `scripts/dev/chordotomy-setup.sh`                                       | `scripts/chordotomy-setup.sh`                                                                                          |
| `scripts/dev/fix-music-venvs.sh`                                        | `scripts/fix-music-venvs.sh`                                                                                           |
| `scripts/dev/lib.test.sh`                                               | `scripts/lib.test.sh`                                                                                                  |
| `lib.sh`: `verify_file`, `short_version`, `venv_version`, `repair_venv` | `scripts/lib.sh`                                                                                                       |
| `flake/checks/audio-cpp-read-only.nix`                                  | the repository's `flake.nix` checks                                                                                    |
| —                                                                       | `flake.nix`, `flake.lock`, the README's `scripts/` section, `.github/workflows/ci.yml`, rewritten hints in the scripts |

The nine scripts are `scripts/dev`'s music share: 2249 of the 7586 lines there. Everything else in
that directory is about *this* repository (lint gates, build and deploy helpers), which is why the
music half never belonged next to it.

## Why `music-stack` and not the two published music inputs

- `music-ai-libs` is the payload library the launchers import (`lib/music_*.py`, stdlib suite). Ops
  scripts would have turned it into a library plus an operations dump.
- `nixos-music` is the SuperCollider/audio-creation stack: `pkgs.music.*`, UGen plugins, quarks. No
  venv, torch or `/zero` concern.
- `music-stack` already owns exactly this: "provisioning, pins and smoke tests for the Python
  environments the music-AI work on trantor runs out of `/zero/ai/music-ai`", and its
  `docs/stack.md` lists `/etc/nixos` as wiring only. The scripts were the missing half of that repo.

## How the host consumes it

- `flake.nix`: `music-stack.url = "github:neg-serg/music-stack"`, `inputs.nixpkgs.follows`.
- `modules/media/audio/music-tagging.nix`: the weekly chain is
  `"${inputs.music-stack.outPath}/scripts/music-refresh.sh"` instead of
  `config.lib.neg.path "scripts/dev/music-refresh.sh"`. That was the only functional reference in
  the tree; the other eight were comments and Justfile recipes.
- `Justfile`: `music_ops := env("HOME") + "/src/nix/music-stack/scripts"`; every `music-*` recipe
  depends on `music-ops-check` (a readable error when the checkout is missing) and runs the live
  checkout, the same split `pleamar-sync` uses. The timer reads the pinned input instead.
- `scripts/dev/flake-bump-own.sh`: `music-stack` joined the weekly own-input bump list.

What stayed: the launchers (`modules/user/nix-maid/cli/local-bin/bin/music-*`, `_music_ai_env.sh`),
the option tree `features.media.audio.musicTagging.*`, the systemd units and all of the
PipeWire/MPD/aurora/hardware plumbing. Those are host integration, not stack operations.

## Decisions taken with the move

- **The scripts keep their names.** `music-ai-rocm.sh` is mentioned by the repo's own docs and by
  `music-ai-status.sh` hints; renaming would have churned references for cosmetics.
- **The hints inside the scripts now say `scripts/<name>.sh`**, not `just <recipe>`: the scripts no
  longer know about this Justfile. The recipes still exist for interactive use.
- **`music-ai-rocm.sh` lost its `nix build "$REPO_ROOT#music-ai-libs"`.** The instructions block now
  takes `MUSIC_AI_LIB` (what the wrappers export) and falls back to
  `nix build github:neg-serg/music-ai-libs` — that path only prints a hint.
- **The checks moved with their subject**: `audio-cpp-read-only` now runs in the music-stack flake
  (the model fetcher's read-only contract), and the venv helpers' self-test runs there too, because
  that is where the helpers live. `nix flake check` there is seconds: no GPU, venv or `/zero`.

## Verification

- In the new repository: `nix flake lock`, `nix flake check -L` green (2 checks),
  `bash scripts/lib.test.sh` 16/16.
- Here: `just fmt`, `just lint` (14 gates), `just check` (22 checks), the trantor toplevel built
  (`nix build .#nixosConfigurations.trantor.config.system.build.toplevel`).
- The host's own drift risk is accepted: the recipes run the checkout, the timer runs the pin.

## Gaps to fix later

1. ~~The `venv-analysis` / `venv-mtg` / `venv-moss` environments are still documented by the scripts
   only.~~ Closed the same day (`8b9088c`): each has an `envs/<tool>/` entry with `env.conf`, the
   measured requirements dump, a smoke test and a README; `./status.sh` now reports seven
   environments and passes for all of them. There is no `setup.sh` for these three on purpose —
   their runtime comes from a non-PyPI source and the same pass fetches the weights, so the script
   in `scripts/` is the only recipe.
1. **The `music` lint gate still builds `.#music-index-tools` and `.#music-ai-libs` on every
   commit.** Both are inputs and the build is a store hit in practice, so it stays for now.
1. **`docs/` is local-only and gitignored here**, so the old `docs/howto/local-music-ai.md`
   references were already dead when the scripts moved; the scripts' headers are the documentation
   now.
