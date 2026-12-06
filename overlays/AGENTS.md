# AGENTS usage for overlays/

Scope

- Applies to the host package set under `overlays/`.
- Repo-wide conventions still apply.

Guidelines

- Package recipes live in their owning repositories; this tree only wires them through
  `overlays/*.nix`, aggregated by `overlays/default.nix` (domains: functions/tools/media/dev/gui),
  and passes machine-local inputs at the call site.
- Prefer overlays + `callPackage` over ad-hoc nixpkgs edits; pass `inputs` following existing
  overlay patterns when required.
- Recipe `meta` and fetcher rules belong to the owning repository; overlays here only apply
  host-wide fixes and keep the attribute names stable.
- Put small helper scripts intended for `$PATH` in `modules/user/nix-maid/cli/local-bin` with clear
  names and minimal dependencies.
- Rust crates live in `github:neg-serg/rust-pkgs` (live checkout `~/src/nix/rust-pkgs`), which owns
  their manifests, lockfiles and `package.nix` files. Its overlay is applied in `flake/lib.nix` and
  calls every `package.nix` against this package set, so a crate is reachable as
  `pkgs.rustPkgs.<crate>`; `overlays/default.nix` merges that set into `pkgs.neg` and applies
  `lib.slim` there. Do not copy a crate back in and do not repeat the crate list here.

## Where the extracted packages live

`flake.nix` names the inputs. The table maps a moved package set to its owner and to what stays
here; no recipe lives in this tree, so a name that is missing here has no owner — look in
`flake.nix` before creating anything.

| Attribute(s)                                                                                         | Owner                                  | Host-side constraint                                                                                                                                                       |
| ---------------------------------------------------------------------------------------------------- | -------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pkgs.rustPkgs.<crate>`, `pkgs.neg.<crate>`                                                          | `rust-pkgs` (overlay)                  | crate list, lockfiles and the slimming levers live there; this covers `hypr-win-list`, `mpd-voice`, `shtoy`, `music-index-tools`; their old standalone inputs stay retired |
| `pkgs.neg.llm-proxy`                                                                                 | `llm-proxy`                            | `llmctl` stays in this tree: host fleet controller, not a portable tool                                                                                                    |
| `pkgs.neg.rag-search`                                                                                | `rag-search`                           | nix-maid links the CLI; the host keeps the reranker service, model/port environment and Telegram units                                                                     |
| `pkgs.neg.kitty-font-zoom`                                                                           | `kitty-font-zoom`                      | the watcher stays a live link; the old multicall copy is gone from rust-pkgs                                                                                               |
| `pkgs.neg.iosevka-neg.<variant>`                                                                     | `nixos-pkgs`                           | private build plan; do not restore a separate input                                                                                                                        |
| `pkgs.nix-eval-patched`, `pkgs.nix-det-pgo`                                                          | `nix-optimized`                        | `overlays/dev.nix` calls `prev.callPackage`; keep the top-level names                                                                                                      |
| `pkgs.music.*`                                                                                       | `nixos-music` (overlay)                | SC quarks, UGen plugins, Dirt-Samples, VST hosting and their builders                                                                                                      |
| `pkgs.neg.aurora`, `aurora-headphones`, `aurora-plugins`, `pkgs.aura`                                | `aurora` (`git+ssh`), `aurora-plugins` | the host keeps the preferences and the extension symlink                                                                                                                   |
| `pkgs.neg.dsh`                                                                                       | `dsh-app`                              | receives `dsh-patch` from here; the host keeps units, the sops wrapper and the plugin forks                                                                                |
| `pkgs.neg.nightjob`                                                                                  | `nightjob`                             | `modules/dev/rocm.nix` only installs it                                                                                                                                    |
| `pkgs.neg.webstep`                                                                                   | `webstep`                              | `modules/llm/pkgs.nix` only installs it; the models it drives (`modules/llm/gui.nix`) stay here                                                                            |
| `pkgs.wl`, `pkgs.wl-switcher`                                                                        | `wl`                                   | the host keeps the extension symlink and the preferences                                                                                                                   |
| `lazytail`                                                                                           | `lazytail` (fork)                      | top-level name kept; the `rustSlim` wrap stays here; a bump is a commit in the fork                                                                                        |
| `pkgs.elio`, `pkgs.oaa`, `pkgs.neg.omniroute`, `pkgs.waylandar`                                      | `nixos-pkgs`                           | `waylandar`'s upstream source pin is an input there                                                                                                                        |
| `pkgs.neg.renoise-redux`                                                                             | `nixos-music`                          | the host passes the licensed `renoise-src` path input                                                                                                                      |
| `pkgs.neg.rsmetrx`, `.tint`, `.genlc`, `.tgchat-rs`, `.telegram-notify`, `.sing-box-proxy`, `.lusty` | one repository per tool                | consumed as the repository's package output; no local recipe                                                                                                               |
| `pkgs.hyprwhspr`, `pkgs.wallhaven`                                                                   | `vicinae-extensions`                   | the module keeps the package list and the extension symlinks                                                                                                               |
| `pkgs.neg.music-ai-libs`                                                                             | `music-ai-libs`                        | the payloads and the launchers (`launchers/`, `launchers.nix`) live there; the host passes interpreter, venv/model and payload values (see below)                          |
| — (no package; `scripts/`)                                                                           | `music-stack`                          | the timer and the `features.media.audio.musicTagging.*` options stay here; the host reads `scripts/music-refresh.sh` from the input                                        |
| `pkgs.music.midi-transcribe`                                                                         | `nixos-music`                          | the host passes its payload path to the launcher in `music-ai-libs` (`venv-denoise`; CPU on this host)                                                                     |

## Hard constraints

- `ouch`: `overlays/vendored-sources.nix` deliberately keeps `finalPrev.callPackage` and pins the
  five compression inputs from that package set. Resolving them from the later fixpoint selects the
  local trim overrides and changes the derivation; keep the call shape.
- `vicinae`: `overlays/gui.nix` imports `override.nix` with its original `prev`, which preserves the
  dependency fixpoint and the `drvPath`. Keep patch bytes, basenames and order unchanged.
- HyprCapture: the NixOS plugin overlay imports it with `final prev`, the base flake package with
  `pkgs pkgs`. The two derivations are intentional, not duplication to unify.
- Hyprland plugins: `modules/user/nix-maid/hyprland/overlay.nix` calls the repository's
  `overlay.nix` with the original `final prev`, which keeps the compositor ABI and every plugin
  `drvPath`. Compositor/Aquamarine patches, setup units, Lua and host policy stay here; keep plugin
  patch bytes, basenames and order unchanged.
- `switch-to-configuration-ng`: the patch lives in `nixos-pkgs/packages/switch-to-configuration-ng`,
  applied by `overlays/migrated.nix`. Its source ships inside nixpkgs itself, so a nixpkgs bump can
  move `main.rs` under the patch: rebase there, keep the bytes the guard asserts on, re-lock here.
  The guard runs from `just check` and as a check in the owning repository.
- `rom`, `camilladsp`, `mprime` and the `newt`/`sqliteodbc`/`bmake` source repoints live in
  `nixos-pkgs` (`overlays/migrated.nix`, `overlays/fix-sources.nix`); the host keeps no patch files.
  The `hyprscratch` keep-alive exit is committed in that fork, and the overlay only selects its
  default output.
- The licensed Renoise/Redux installers cannot live here (GitHub's 100 MB limit, and pure evaluation
  rejects absolute paths): they sit under `$XDG_DATA_HOME/nixos-src/renoise` and arrive as the
  `renoise-src` path input, so a clone without that directory fails to evaluate them.

## Music-AI launchers

- The payload libraries (`music_embed`, `music_tags`, `music_mtg`, `music_describe`, `moss_music`,
  `music_analysis`, `music_mt3`, `music_rave`, `music_rave_vc`, `music_roformer`, `music_stems`,
  `music_transcribe`, `speech_clone`) and the launchers (`audio-analysis`, `audio-beats`, `demucs`,
  `groovae`, `midi-transcribe-gpu`, `moss-music`, `music-describe`, `music-embed`, `music-mtg-tags`,
  `music-tags`, `pitch-f0`, `rave`, `rave-vc`, `seed-vc`, `stems`, `triposr`, `tts-clone`,
  `whisperx`, and the shared `_music_ai_env.sh`) live in `music-ai-libs`. `launchers.nix` renders
  the scripts; the host passes `musicAiBase` (`/zero/ai/music-ai`), the interpreter, the venv/model
  paths and `pkgs.neg.music-ai-libs` from `local-bin.nix`, then links the package names into
  `~/.local/bin`.
- `basic-pitch`, `song2midi`, `transcribe-high` and `rembg` were removed on 2026-12-03: their pip
  venvs held only the virtualenv shims (and `rembg` had lost `click`). `rave` and `rave-vc` came
  back on 2026-12-04 after `venv-rave311` was rebuilt, `groovae` gained a launcher then, and
  `midi2tidal` went with the Tidal integration. Bringing a removed launcher back means rebuilding
  its venv first.
- `mt3` and `stems-all` were removed on measurements: on three MAESTRO clips and a synthetic band
  the installed MR-MT3 checkpoint scored note F1 0.16-0.25 and 0.09 against 0.92-0.99 for
  `midi-transcribe-gpu` (`robust`/`hft`, 50 ms onset tolerance), and `stems-all` ran the same
  `htdemucs_ft`/`htdemucs_6s` models as `demucs` behind a second CLI. Do not re-add either without
  re-running that comparison.
- `just music-selftest` builds the same package. The operations scripts (ROCm swap, model mirrors,
  venv repair, refresh) live in `github:neg-serg/music-stack`. Do not add `music_*.py` or
  `speech_*.py` payloads back next to the launchers.
- `midi-transcribe-gpu` runs `${pkgs.music.midi-transcribe}/lib/midi-transcribe` through
  `venv-denoise`, wired by `@MIDI_TRANSCRIBE_PAYLOAD@`. Despite the name it runs on the CPU here:
  that venv carries a `cu130` torch and this host has no CUDA device (~5 s per 30 s clip for
  `robust`, ~16 s for `hft`).

## Telegram

- `telegram-notify` exposes owner-only inline-button actions through
  `PILL_BOT_CALLBACK_DATA/HOOK/REPLY`; the rollout-disable command and reply live in
  `hosts/trantor/services/telegram-units.nix`, not in a local patch.
