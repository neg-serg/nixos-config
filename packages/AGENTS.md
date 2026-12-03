# AGENTS usage for packages/

Scope

- Applies to packaging under `packages/` (host overlays and `local-bin/`).
- Repo-wide conventions still apply.

Guidelines

- Package recipes live in their owning repositories; this tree only wires them through
  `packages/overlays/*.nix`, aggregated by `packages/overlay.nix` (domains:
  functions/tools/media/dev/gui), and passes machine-local inputs at the call site.
- Prefer overlays + `callPackage` over ad-hoc nixpkgs edits; pass `inputs` following existing
  overlay patterns when required.
- Recipe `meta` and fetcher rules belong to the owning repository; overlays here only apply
  host-wide fixes and keep the attribute names stable.
- Put small helper scripts intended for `$PATH` in `packages/local-bin` with clear names and minimal
  dependencies.
- Rust crates are no longer packaged here: they live in `github:neg-serg/rust-pkgs` (live checkout
  `~/src/nix/rust-pkgs`), which owns their manifests, lockfiles and `package.nix` files. Its overlay
  is applied in `flake/lib.nix` and calls every `package.nix` against this package set, so a crate
  is reachable as `pkgs.rustPkgs.<crate>`; `packages/overlay.nix` merges that set into `pkgs.neg`
  and applies `lib.slim` there. Do not copy a crate back in and do not repeat the crate list here.
  This also covers `hypr-win-list`, `mpd-voice`, `shtoy` and `music-index-tools`: their old
  standalone inputs stay retired, and their behavioral checks live beside the crates.
- `llm-proxy` (the context guard in front of llama-swap) is no longer packaged here either: it lives
  in `github:neg-serg/llm-proxy` with its stdlib test suite, and `packages/overlay.nix` calls
  `final.callPackage (inputs.llm-proxy + "/package.nix")` to keep the `pkgs.neg.llm-proxy` name.
  `llmctl` deliberately stays in the tree: it is this host's fleet controller (unit inspection, the
  `/etc/nixos` commit helper, the measured model catalog), not a portable tool.
- `rag-search` lives in `github:neg-serg/rag-search` (live checkout `~/src/nix/rag-search`) with its
  stdlib behavior/portability suite and Nix wrapper. `packages/overlay.nix` keeps the
  `pkgs.neg.rag-search` name, and nix-maid links it as `~/.local/bin/rag-search`. The host keeps the
  reranker service, model/port environment and Telegram units; do not copy the Python payload back.
- `kitty-font-zoom` lives in `github:neg-serg/kitty-font-zoom` (live checkout
  `~/src/nix/kitty-font-zoom`) with the watcher, focused Rust CLI and offline tests. The host keeps
  the live watcher link and key/mouse bindings, uses `pkgs.neg.kitty-font-zoom` for the command, and
  removes the old multicall copy from rust-pkgs; do not copy either source back into this tree.
- The custom Iosevka builds and their private build plan live in `github:neg-serg/nixos-pkgs` (live
  checkout `~/src/nix/nixos-pkgs`), exposed as `pkgs.neg.iosevka-neg.<variant>`. Do not restore a
  separate `iosevka-neg` flake input or module argument.
- The Nix builds are no longer packaged here either: `nix-eval-patched` (upstream Nix plus the
  evaluation-speedup patch stack) and `nix-det-pgo` (Determinate Nix rebuilt with PGO) live in
  `github:neg-serg/nix-optimized` (live checkout `~/src/nix/nix-optimized`).
  `packages/overlays/dev.nix` calls
  `prev.callPackage (inputs.nix-optimized + "/<package>/package.nix")` and keeps the top-level
  `pkgs.nix-eval-patched` / `pkgs.nix-det-pgo` attribute names. Do not add a Nix patch stack back
  into this tree.
- The SuperCollider live-coding stack is no longer packaged here either: UGen plugins, sclang
  quarks, Dirt-Samples, VST hosting and their shared `mkScQuark`/`mkScPlugin` builders live in the
  `github:neg-serg/nixos-music` repository (live checkout `~/src/nix/nixos-music`) and arrive as the
  `nixos-music` flake input, reachable as `pkgs.music.<name>`. Do not add an SC package back into
  this tree.
- `aurora`, `aurora-headphones` and `aurora-plugins` are no longer packaged here either: the
  player's recipe (`nix/package.nix`, with its desktop entry, icon and the `runtime-libs.nix` list
  the devShell shares) lives in `github:neg-serg/aurora` (live checkout `~/src/nix/aurora`, consumed
  over `git+ssh`), the plugins' recipe in `github:neg-serg/aurora-plugins`. `packages/overlay.nix`
  calls both through `final.callPackage (inputs.<repo> + "/nix/package.nix")` against this flake's
  package set, which keeps the `pkgs.neg.aurora*` names. Do not add the player or a plugin package
  back into this tree. The Vicinae extension lives there too (`vicinae/package.nix`, sources in
  `vicinae/aura/`), and `packages/overlays/gui.nix` calls it the same way for `pkgs.aura`.
- The DeepSeek Harness packaging is no longer here either: `package.nix`, the official Node build,
  the lockfile and the terminal-profile data (roster, agent presets, caretaker, XDG migration, neg
  theme) live in `github:neg-serg/dsh-app` (live checkout `~/src/nix/dsh-app`), and the host keeps
  the units, the sops-backed wrapper and the two third-party plugin forks. `packages/overlay.nix`
  calls `final.callPackage (inputs.dsh-app + "/package.nix") { inherit (final.neg) dsh-patch; }`, so
  `pkgs.neg.dsh` keeps its name and still runs this tree's `dsh-patch`. Do not add the harness or
  its profile data back into this tree.
- `nightjob` (the unattended GPU job runner) lives in `github:neg-serg/nightjob` (live checkout
  `~/src/nix/nightjob`) with its wrapper PATH and its stdlib test suite; `packages/overlay.nix`
  calls `final.callPackage (inputs.nightjob + "/package.nix")` for `pkgs.neg.nightjob`, and
  `modules/dev/rocm.nix` only installs it. Do not add the script back under `modules/dev/`.
- `wl` (the Vulkan wallpaper daemon) and its Vicinae extension are not packaged here either: the
  recipe (`package.nix`) and the extension (`vicinae/`) live in `github:neg-serg/wl` (live checkout
  `~/src/nix/wl`). `packages/overlays/gui.nix` calls
  `final.callPackage (inputs.wl + "/package.nix")` and `... + "/vicinae/package.nix"` against this
  package set, which keeps the `pkgs.wl` / `pkgs.wl-switcher` names; the extension sources used to
  sit in `files/gui/vicinae-extensions/` and the host only keeps the symlink and the preferences. Do
  not add the daemon or its extension back into this tree.
- `lazytail` (the terminal log viewer) is the neg-serg fork of `raaymax/lazytail`; the fork owns the
  recipe (`package.nix`) and a flake (live checkout `~/src/nix/lazytail`), and
  `packages/overlay.nix` calls `final.callPackage (inputs.lazytail + "/package.nix")` while keeping
  the top-level `lazytail` name and the `rustSlim` wrap. A source bump is a commit in that fork and
  a re-lock here (`just bump-own` covers it); do not add the recipe back into this tree.
- `elio`, `oaa-cli`, `omniroute` and `waylandar` are not packaged here either: they live in
  `github:neg-serg/nixos-pkgs` with the rest of the fetch-and-wrap recipes (`elio`, `oaa` and
  `waylandar` top-level, `omniroute` under `neg`). The host still addresses them as `pkgs.elio`,
  `pkgs.oaa`, `pkgs.neg.omniroute` and `pkgs.waylandar`; `waylandar` keeps its upstream source pin
  as a `waylandar` input there (the host makes it follow). `renoise-redux`'s recipe lives in
  `github:neg-serg/nixos-music`; this tree passes the licensed `renoise-src` path input at the call
  site. Do not add these recipes back.
- `ouch` and its Unix-permissions patch live in `github:neg-serg/nixos-pkgs` under `packages/ouch/`,
  with a standalone `ouch` package output. `packages/overlays/vendored-sources.nix` deliberately
  keeps the `finalPrev.callPackage` and pins the five compression inputs from that package set:
  resolving them from the later fixpoint selects the local trim overrides and changes the
  derivation. Keep the call shape; do not copy the recipe or patch back into this tree.
- The manually pinned `vicinae` package and its five patches live in `github:neg-serg/nixos-pkgs`
  under `packages/vicinae/`; `packages.nix` there exposes a standalone `vicinae` output.
  `packages/overlays/gui.nix` imports `override.nix` with its original `prev` instead of adding the
  package to the later migrated overlay, preserving both the dependency fixpoint and `drvPath`. Keep
  patch bytes, basenames and order unchanged during moves; do not copy the override or patches back
  into this tree.
- HyprCapture's source pin and upstream-recipe wrapper live in `github:neg-serg/nixos-pkgs` under
  `packages/hyprcapture/`. The NixOS plugin overlay imports it with `final prev`, while the base
  flake package uses `pkgs pkgs`; their different derivations are intentional, not duplication to
  unify. Do not move the wrapper into a later overlay or copy the source pin back into this tree.
- The complete ported Hyprland plugin set lives in `github:neg-serg/nixos-pkgs` under
  `packages/hyprland-plugins/`, including its four plugin patches and standalone package outputs.
  `modules/user/nix-maid/hyprland/overlay.nix` calls its `overlay.nix` with the original
  `final prev`; this preserves the compositor ABI and every plugin `drvPath`. Compositor/Aquamarine
  crash patches, setup units, Lua and host policy deliberately remain in this tree. Keep plugin
  patch bytes, basenames and order unchanged, and do not copy the recipes back.
- The two Vicinae extensions without a subject repository — `hyprwhspr` (dictation control) and
  `wallhaven` (wallpaper browser) — moved to `github:neg-serg/vicinae-extensions` (live checkout
  `~/src/nix/vicinae-extensions`), which owns the sources and a recipe per extension.
  `packages/overlays/gui.nix` calls `final.callPackage (inputs.vicinae-extensions + "/<name>.nix")`
  against this package set, so `pkgs.hyprwhspr` / `pkgs.wallhaven` keep their names; the module
  (`modules/user/nix-maid/apps/vicinae.nix`: package list and the symlinks into
  `~/.local/share/vicinae/extensions/`) stays. The shared `mkVicinaeExtension` builder and
  `files/gui/vicinae-extensions/` are gone. Do not add an extension back into this tree.
- The music/audio-AI payload libraries (`music_embed`, `music_tags`, `music_mtg`, `music_describe`,
  `moss_music`, `music_analysis`, `music_mt3`, `music_rave`, `music_rave_vc`, `music_roformer`,
  `music_stems`, `music_transcribe`, `speech_clone`) live in `github:neg-serg/music-ai-libs` (live
  checkout `~/src/nix/music-ai-libs`) with their stdlib suite. The launchers, the venv paths, the
  model directories and the rendered `_music_ai_env.sh` stay here: `audio-analysis`, `audio-beats`,
  `demucs`, `groovae`, `midi-transcribe-gpu`, `moss-music`, `music-describe`, `music-embed`,
  `music-mtg-tags`, `music-tags`, `pitch-f0`, `rave`, `rave-vc`, `seed-vc`, `stems`, `triposr`,
  `tts-clone` and `whisperx` run the package payloads or a pip venv under `/zero/ai/music-ai`, while
  `modules/user/nix-maid/cli/local-bin.nix` renders `@MUSIC_AI_LIB@` from `pkgs.neg.music-ai-libs`.
  `basic-pitch`, `song2midi`, `transcribe-high` and `rembg` were removed on 2026-12-03: their pip
  venvs held only the virtualenv shims (and `rembg` had lost `click`), so every call died on
  `ModuleNotFoundError`/`No such file`. `rave` and `rave-vc` came back on 2026-12-04 after
  `venv-rave311` was rebuilt, and `groovae` gained a launcher then; `midi2tidal` lived only until
  the Tidal integration was removed. The payloads those launchers drive stay in `music-ai-libs`;
  bringing a removed one back means rebuilding its venv first. `mt3` and `stems-all` followed the
  same day, on measurements rather than rot: on three MAESTRO clips and a synthetic band the
  installed MR-MT3 checkpoint scored note F1 0.16-0.25 and 0.09 against 0.92-0.99 for
  `midi-transcribe-gpu` (`robust`/`hft`, 50 ms onset tolerance), with its onsets ~50 ms early and
  spread ±200 ms; `stems-all` ran the same `htdemucs_ft`/`htdemucs_6s` models as `demucs`, behind a
  second CLI. Do not re-add either without re-running that comparison. `just music-selftest` /
  `scripts/dev/music-ai-rocm.sh` build the same package. Do not add `music_*.py` or `speech_*.py`
  payloads back under `packages/local-bin/lib/`.
- `midi-transcribe` is packaged in `github:neg-serg/nixos-music`; its payload selects CUDA when the
  interpreter provides it and falls back to CPU. `packages/local-bin/bin/midi-transcribe-gpu` runs
  `${pkgs.music.midi-transcribe}/lib/midi-transcribe` through the host's `venv-denoise`, wired by
  `@MIDI_TRANSCRIBE_PAYLOAD@` in `modules/user/nix-maid/cli/local-bin.nix`. Despite the name it runs
  on the CPU here: that venv carries a `cu130` torch and this host has no CUDA device (2026-12-03,
  `torch.cuda.is_available()` false; ~5 s per 30 s clip for `robust`, ~16 s for `hft`). Do not copy
  the payload back under `/zero/ai/music-ai/`.
- The patched `rom` and `camilladsp` overrides live in
  `github:neg-serg/nixos-pkgs/overlays/migrated.nix` with their patch files; the host keeps no
  copies. Both preserve the original `prev` call shape and apply the patch list last. `mprime` and
  the dead-source repoints for `newt`/`sqliteodbc`/`bmake` live in `nixos-pkgs` as well
  (`overlays/migrated.nix`, `overlays/fix-sources.nix`). The `hyprscratch` keep-alive exit is
  committed in `github:neg-serg/hyprscratch`; the host overlay only selects that package's default
  output, with no local patch file.
- The `switch-to-configuration-ng` user-switch skip and the guard that pins it live in
  `github:neg-serg/nixos-pkgs` under `packages/switch-to-configuration-ng/`, applied by
  `overlays/migrated.nix`. The program's source ships inside nixpkgs itself
  (`pkgs/by-name/sw/switch-to-configuration-ng`, no upstream repository), so a nixpkgs bump can move
  `main.rs` under the patch: rebase it there, keep the patch bytes the guard asserts on, and re-lock
  here (`just bump-own`). The guard runs from `just check` here and as
  `checks.<system>.switch-patch-guard` in the owning repository.
- `telegram-notify` exposes owner-only inline-button actions through
  `PILL_BOT_CALLBACK_DATA/HOOK/REPLY`; the rollout-disable command and reply live in
  `hosts/trantor/services/telegram-units.nix`, not in a local patch.
