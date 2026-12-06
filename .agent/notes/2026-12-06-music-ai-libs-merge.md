# 2026-12-06 — music-ai-libs folded into music-stack

Status: merged, published (`github:neg-serg/music-stack`, `6152acf`), wired and built.
`github:neg-serg/music-ai-libs` is superseded; its history stays for the old pins.

## What moved

`package.nix`, `launchers.nix`, `lib/`, `launchers/`, `test_music_libs.py` and the payload README
now live under `libs/` in `music-stack`.

## Why one repository

The two trees were extracted from this host tree within two weeks (payloads 2026-11-25, operations
2026-12-04) and share one cadence: a payload change usually arrives with the venv/model pin that
runs it, and `scripts/music-refresh.sh` already cites payload commits. Both flakes pinned the same
nixpkgs revision, carried the same CI template and described the same host contract, so the split
bought a second `flake.nix`, a second lock and a second bump without a technical boundary behind it.

## What stays separate in the flake

`checks.build`, `checks.launchers` and `checks.unit` cover the payloads (stdlib-only at import time:
no venv, no model, no GPU); `checks.lib-self-test` and `checks.audio-cpp-read-only` cover the
operations helper layer. Scripts that need `/zero`, a GPU or a venv stay out of CI on purpose.

## Host wiring

- `flake.nix`: one input, `music-stack`; `music-ai-libs` removed.
- `overlays/tools.nix`: `callPkg (inputs.music-stack + "/libs/package.nix")`.
- `modules/user/nix-maid/cli/local-bin.nix`: `inputs.music-stack + "/libs/launchers.nix"`.
- `modules/media/audio/music-tagging.nix` and the `Justfile`'s `music_ops` path are unchanged: both
  already pointed at `music-stack`.
- The package attribute is `pkgs.neg.music-ai` (`.#music-ai`) since the same day: the `-libs` suffix
  said nothing the `libs/` path does not already say.
