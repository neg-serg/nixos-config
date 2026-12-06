# Script review — what stays, what moves, what dies (2026-12-06)

Superseded in part by `2026-12-06-devchecks-port.md`: the eleven `check-*` gates and
`lint-guards.sh` are now one Python package, and "keep; trim only" for `nixos-eval-gate.sh` was
replaced by a move-only split into `scripts/dev/eval-gate/`. The size table and the per-script
verdicts below describe the tree as it was before that pass.

Status: the lint-driver bug is fixed; the telegram, music-launcher, dsh-session and aurora-feed
moves are done; `nix-apps status` is batched, the Hyprland gate fails on undefined variables, and
the dead items are removed. The gate suite was later merged (see "Follow-up"), and the rollout pair
stays because auto-deploy will return. Measurements were taken on trantor on 2026-12-06.

## Baseline

The tree carries ~100 script files and ~13.5k lines, 15 % of the repository:

| group                             | files | lines | what it is                                      |
| --------------------------------- | ----- | ----- | ----------------------------------------------- |
| `scripts/dev/`                    | 33    | 4 808 | repo gates, build/deploy/eval helpers, one-offs |
| `modules/llm/llmctl.py`           | 1     | 2 997 | the host's llama-swap fleet controller          |
| host glue (modules, hosts, files) | 46    | 5 245 | systemd bodies, audio/net/user helpers          |
| `local-bin/bin/` launchers        | 20    | 452   | music-AI payload wrappers                       |

Measured costs that decide the "rewrite it in Rust" question:

| measurement                            | value                            | how                                                                                       |
| -------------------------------------- | -------------------------------- | ----------------------------------------------------------------------------------------- |
| `just lint`, all 13 gates              | **0.5 s**                        | `LINT_TIMING=1 just lint`; python 0.48 s, nix 0.13 s                                      |
| `bash -c true`                         | 1.4 ms                           | hyperfine, 2 087 runs                                                                     |
| a 250–1 000-line Bash script, `--help` | 2.5–4.1 ms                       | nix-apps, eval gate                                                                       |
| `llmctl.py --help`                     | 54.9 ms                          | hyperfine, 54 runs (imports + argparse)                                                   |
| eval gate hit                          | 55 ms tier A, 34 ms tier B       | measured with a temp cache; the default `~/.cache` is not writable in a sandboxed session |
| eval gate miss                         | ~0.44 s label / ~2.2 s toplevel  | same; Nix evaluates 2 232 derivations                                                     |
| `nix-apps status`, 73 roots            | 38.6 s → 2.9 s cold / 0.7 s warm | batched; output byte-identical                                                            |
| aurora scope feed, 48 kHz              | 0.54 % of one core               | 5.4 ms per second of audio                                                                |

Conclusion: **speed is not a reason to port the remaining scripts to Rust.** The expensive parts are
Nix evaluation, model inference and the network. Bash startup is 2–4 ms; a Rust binary would save
1–2 ms of it. The one measured script-level waste was `nix-apps`, where a CLI loop paid one Nix
process per root — a batching bug, not a language problem; fixed in `b11ef310`.

## The gate driver was silently passing failures (fixed)

`lint.sh:261` invokes each gate as `"gate_$name" || rc=$?`. Bash suspends `set -e` for the whole
body of a function called in a `||` list, so a gate's exit status is only its **last** command. In
practice:

- `statix check` exited 1 on `modules/llm/llama-swap.nix:117` (`models = models;`);
- `deadnix --fail` exited 1 on the unused `cfg` in `modules/llm/ollama.nix:7`;
- `lint-guards.sh` succeeded afterwards, so the `nix` gate reported **pass**, and `just lint` said
  "all 13 gates passed" while printing both errors.

The same mechanism masked a failing `ruff` in `gate_python` whenever `black` passed.

Fix: multi-command gates now return explicitly (`statix … || return $?`, `deadnix … || return $?`,
`ruff … || return $?`), with a comment at `lint.sh:87` explaining the trap. The two findings were
fixed (`inherit models;`, unused `cfg` removed), `just lint` is green with the gate actually
enforcing, and `just check` passed. This is the highest-value outcome of the review: the suite was
not doing what its own comments claimed.

`check-hyprland-vars.sh` had the same class of bug from the other side: it counted undefined
variables and then only said "Don't fail - just warn". It reported 0 warnings, and now returns 1
(`25d2cb16`); verified with a synthetic `$typo` (rc 1) and the real tree (rc 0).

### Telegram sender moved (done)

`hosts/trantor/telegram/send.sh` (156 lines) is gone: the sender is now `telegram-notify`'s
`src/send.rs` (commit `3d9ca76`, pushed), and the host wrapper in `hosts/trantor/telegram.nix` only
names the two secret files. The CLI is unchanged, so no unit changed. The crate's 15 unit tests
cover parsing, entity stripping, chunking and message shape; a local HTTP server proved the
400-to-plain fallback and multi-chunk delivery. The `security-regressions` check now greps the
sender source for `-K -` and `text@PATH` instead of the deleted shell file.

## The rule

A script earns a place in this tree when it is one of:

1. **a test of this repo's own contract** — the lint gates, `build-toplevel`, `eval-gate`, the
   self-tests. They must version with the tree; an external input would turn every gate edit into a
   lock bump.
1. **a unit body or host wiring** — a script rendered by `replaceVars` into a systemd unit, a
   wrapper that names store paths, a udev helper. It has no other home.
1. **a payload wrapper** — only while the payload's owner cannot ship the wrapper itself.

Everything else belongs to the subsystem it operates. The music-operations extraction
(`2026-12-06-music-stack-extraction.md`) is the template: it moved 2 249 lines whose subject was
`/zero/ai/music-ai`, not the NixOS configuration.

## Verdicts

### A. Repo gates — keep, with four cleanups

The whole suite is 0.5 s. A compiled checker would add a build, a distribution path and a second
parser for the same tree, and could save at most ~0.4 s. Keep Bash.

| file                             | lines    | verdict                                                                                                              |
| -------------------------------- | -------- | -------------------------------------------------------------------------------------------------------------------- |
| `lint.sh`                        | 306      | keep; driver bug fixed                                                                                               |
| `lib.sh`                         | 167      | keep — `repo_root`, asserts, `pmap`                                                                                  |
| `lint-guards.sh`                 | 189      | keep — grep table + structural awk rules                                                                             |
| `check-absolute-home.sh`         | 62       | keep; merge candidate with `relative_paths` (optional)                                                               |
| `check-all-syntax.sh`            | 162      | keep; header claims YAML, no YAML section (21 tracked YAML files unchecked)                                          |
| `check-doc-links.sh`             | 60       | keep                                                                                                                 |
| `check-domain-map.sh`            | 66       | keep                                                                                                                 |
| `check-dsh-sessions.sh` + `.mjs` | 26 + 108 | **done**: moved to `dsh-app/scripts` (`c74d909`); the recipe runs the live checkout (`bcbea186`)                     |
| `check-hyprland-vars.sh`         | 77       | keep; now fails on an undefined variable (`25d2cb16`)                                                                |
| `check-markdown-language.sh`     | 58       | keep; two of three allowlist paths are dead (`docs/` was removed)                                                    |
| `check-nix-maid-app-dirs.sh`     | 77       | keep — flake check                                                                                                   |
| `check-nix-wrapper.sh`           | 83       | keep; asserts the source, not that the shim was deployed as `~/.local/bin/nix`                                       |
| `check-osh-syntax.sh`            | 67       | keep; merge into `all_syntax` is possible (−67 lines, optional)                                                      |
| `check-package-annotations.sh`   | 42       | keep                                                                                                                 |
| `check-relative-paths.sh`        | 85       | keep                                                                                                                 |
| `check-shell-palette.sh`         | 201      | keep; runs only in the flake check, so a broken `dircolors` passes the commit hook — adding it to lint costs 0.025 s |

`repo-stats.sh` is a false claim: its header says "`just lint` runs --check", while `lint.sh:191`
records that the gate was removed. `--check` is now reachable only by hand. Decide: wire it back
(costs an eval and README edits on every move) or delete the `--check` half and the comment.

### B. Repo operations — keep

| file                        | lines     | verdict                                                                                                                                  |
| --------------------------- | --------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `nixos-eval-gate.sh` + test | 967 + 144 | keep; trim only (background `nix --version` in tier A, prune the 234-file/14 MB cache, drop the duplicated `ls-files -s` from `.record`) |
| `nix-seed-fods.sh`          | 459       | keep in Bash; generic enough to live in its own repo later, but it must call `nix-prefetch-url` for exact `flat`/`nar` semantics         |
| `flake-bump-own.sh` + test  | 321 + 291 | keep; the 28-name list duplicates `flake.lock`, and the two reject loops are most of the size                                            |
| `build-toplevel.sh` + test  | 48 + 43   | keep — deploy-critical, tested                                                                                                           |
| `eval-bench.sh`             | 141       | **removed** (`ad427dab`): manual-only, stale baseline, the memoised gate is the live path                                                |
| `pending-version.sh`        | 75        | **removed** (`ad427dab`): never run, overlaps `nixos-version` and `nix store diff-closures`                                              |
| `check-lan-https.sh`        | 98        | **removed** (later on 2026-12-06): the Caddy check is a manual anonymous-401 / authenticated-200 probe                                   |
| `repair-rustup-linker.sh`   | 61        | **removed** (later on 2026-12-06); the incident note keeps the wrapper fix for a recurrence                                              |
| `qmk-wellum.sh`             | 108       | keep — keymap sources live under `files/hardware/qmk/`                                                                                   |
| `steam-rct32.sh`            | 73        | keep; move next to `modules/user/games/`                                                                                                 |

### C. Dead, broken or duplicated — delete

| item                                          | lines    | evidence                                                                                                                                                               |
| --------------------------------------------- | -------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `files/kitty/font_zoom.py`                    | 222      | **done** (`bd0ebc04`): no reference; `shells.nix:139-140` deploys the live checkout, and `tooling/treefmt.toml:11` says it moved                                       |
| `modules/system/memory/ksmctl.sh` + `ksm.nix` | 284 + 35 | **done** (`4bc64606`): no caller, no unit, no recipe; libvirtd is off, so a permanent ksmd would scan an empty set. `hardware.ksm.enable` is the switch if VMs return  |
| `mutt-conf/scripts/mimedump`                  | 421      | **done** (`8be0238f`): wired to `X` but broken on NixOS (`/usr/bin/perl`, missing modules); the file and the macro are gone, mutt's attachment view and mailcap remain |
| `hyprland/kitty-glass-frost.sh`               | 201      | **done** (`bd0ebc04`): installed but never invoked by `kitty-glass`; the script, the helper and its package entry are gone                                             |

The rollout pair (`rollout-watch.nix` 658 + `rollout-report.sh` 129) is off on this host — both
flags are false (`hosts/trantor/default.nix:139`, `:262`) — but it is the mechanism to re-enable.
**Decision (2026-12-06): keep it**, because auto-deploy will return; the
`security-regressions-rollout` check asserts the mechanism is absent while the flags are off.

### D. Extract to the owning repository

| item                                          | size | target                                              | why                                                                                                                                                  |
| --------------------------------------------- | ---- | --------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| 18 music-AI launchers + `_music_ai_env.sh`    | 452  | `music-ai-libs` as a parameterised launcher package | **done**: `launchers/` + `launchers.nix` (commit `b34b50f`); host passes the venv/model values and links the names into `~/.local/bin` (`cabe4e3f`)  |
| `files/media/aurora-scope-feed.py`            | 72   | `aurora` (Rust)                                     | **done**: `aurora-scope-feed` in `src/bin` (`95793fe5`); byte-identical to the Python on 130 samples; the host runs the packaged binary (`096dd827`) |
| `hosts/trantor/telegram/send.sh`              | 156  | `telegram-notify` crate                             | **done**: moved to `src/send.rs` (commit `3d9ca76`); the host wrapper keeps only the secret paths                                                    |
| `scripts/dev/check-dsh-sessions.{sh,mjs}`     | 134  | `dsh-app`/`dsh-patch`                               | **done**: moved to `dsh-app/scripts` (`c74d909`); 1 027 artifacts still decode, 0 failed                                                             |
| `.agent/scripts/*.mjs`                        | 201  | a personal agent-tools repo                         | not NixOS configuration, no caller in the tree                                                                                                       |
| `scripts/{upscale-image,ai-upscale-video}.sh` | 261  | `nixos-pkgs` as Bash packages                       | portable CLI tools; the video one is wired to mpv Alt+U, the image one has no caller outside `media.nix`                                             |

Do **not** extract `nix-apps`, `nixos-eval-gate`, `nix-seed-fods`, `reset-dma` or the audio loops:
their content is this host's flake attrs, unit names, PCI IDs or device topology.

### E. Host glue — keep, no rewrite

Unit bodies and session helpers, each named by a `.nix` file that renders it:

- audio: `dsp/{pwout,route,route-headphones}.sh`,
  `hdspe/{aes-wait,init-mixer,reset-dma,set-default}.sh` (`reset-dma.sh` is 424 lines of recovery
  procedure);
- system: `swapfile-ensure.sh`, `net-health/check.sh`, `zapret2/rollout.sh`, `usb-mount.sh`,
  `dbus/consolidate.sh`, `gpu-oc.sh`, `glm-usbmon-priv.sh`;
- session/user: `hypr-start.sh`, `pinentry-qt-with-env.sh`, `wallpaper-sync/wl-monitor-watch.sh`,
  `crawl4ai*.sh`, `mutt_bgrun` + `sync_mail`, `profile-links.sh`, `zsh-config-source.sh`,
  `fastfetch/{fetch,blizzard.sh}`, `herdr/plugins/dsh/bin/*`, `kitty/tab_bar.py`,
  `shell/theme/shell-theme.sh`;
- hosts: `notify/{digest,netops-stale,netops-vpn-watch}.sh`, `hardware/scripts/*`,
  `files/net/firewall-extra.sh`, `transmission/add-trackers.sh`, `apps/free-llm-check.sh`.

Two real issues hide here:

1. **Three automounters on one udev event** — udisks2 (`hardware/config.nix:24`), devmon (`:27`),
   udiskie (`session-helpers.nix:22`) and the root `usb-mount` at `/mnt/<label>`. The root mount is
   the only session-independent path, so it is not redundant, but the actors should be reconciled.
   Unverified: which one wins a race for one stick; a live insert is needed.
1. **`nix-apps` was O(roots) in Nix processes** — one `nix eval --raw` per root in `status`, one
   `nix build` per launcher in `seed`. **Done for `status`** (`b11ef310`): one `attrNames` eval and
   one multi-installable `nix build --dry-run --json` replace the loop; 73 roots went from 38.6 s
   cold to 2.9 s cold / 0.7 s warm with byte-identical output. `seed` remains per-launcher on
   purpose: it runs after a switch and builds the missing roots, where a failed batch would hide
   which launcher is broken.

### F. `llmctl.py` — keep in the tree

It is the host's fleet controller (systemd units, `/etc/nixos` git state, measured catalog), and the
`llm-proxy` split note already decided to keep it. Not a Rust candidate: HTTP, git and prompt
plumbing, 55 ms startup, one GPU. If touched, split the 3 000-line file into `bench.py`, `commit.py`
and `fleet.py` and add the missing tests — a Python maintainability fix, not a port.

## Rust: what to port, what not to

The portable helpers are already Rust: `local-bin-*` multicalls, `hwctl`, `music-index-tools`,
`pwroute`, `wineapps`, `telegram-notify`, `kitty-font-zoom`. What remains is Nix-coupled or a 5-line
payload wrapper.

| candidate              | verdict                                   | reason                                                                                                         |
| ---------------------- | ----------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| lint gates             | no                                        | 0.5 s total; a compiled checker adds a build and a second parser                                               |
| `nixos-eval-gate`      | no                                        | cache-key correctness is the product; Nix evaluation is the cost                                               |
| `nix-seed-fods`        | no                                        | must call `nix-prefetch-url` for exact `flat`/`nar` semantics                                                  |
| `nix-apps`             | no                                        | pure `nix` CLI orchestration; batch the calls                                                                  |
| `ksmctl`               | delete                                    | no consumer, no daemon, no state                                                                               |
| `llmctl`               | no                                        | Python is fine; 55 ms is noise next to a model swap                                                            |
| audio polling loops    | no (for now)                              | a PipeWire-event daemon is a new project, not a port; no measured cost                                         |
| `telegram/send.sh`     | **done**, into `telegram-notify`          | the crate owns the client; the chunking/retry logic now has tests                                              |
| `aurora-scope-feed.py` | **done**, `aurora-scope-feed` in `aurora` | ownership; a Rust reader fits the player and removes Python from the audio path                                |
| music launchers        | no                                        | each is `exec "$PY" "$LIB/payload.py" "$@"`; a Rust multicall would reimplement argument passing, not the work |

If the goal is a *new* reusable tool, the honest shortlist is `nix-seed-fods` (useful to anyone
behind a sandboxed proxy) and `nix-apps` (per-app GC roots are a real gap in the Nix CLI). Both are
medium projects; neither is needed for this host to be clean.

## Phased plan

1. **Fixed today:** lint driver + the two findings it exposed; `just check` passed.
1. **Delete the dead copies** (no behavior change): `font_zoom.py`, `ksmctl.sh` + `ksm.nix` + its
   import, `mimedump` + the `X` macro, `kitty-glass-frost`. **Done** (`bd0ebc04`, `4bc64606`,
   `8be0238f`): ~1.2k lines removed; `just fmt`, `just lint` and `just check` pass.
1. **Speed up `nix-apps`**: batch `status`/`seed`. **Done for `status`** (`b11ef310`): identical
   output on the 73 roots, 38.6 s → 2.9 s cold / 0.7 s warm.
1. **Move `steam-rct32.sh`** next to the games module; update the Justfile path.
1. **Extract the music launchers** into `music-ai-libs`; host passes option values. **Done**
   (`b34b50f`, host `cabe4e3f`): 12 of 18 rendered scripts are byte-identical, the six that source
   the preamble differ only in its store path; `just check` and the toplevel build pass.
1. **Port `telegram-send`** into `telegram-notify`, keeping a host wrapper for the secret paths.
   **Done** (commit `3d9ca76`); `just check` passed and `security-regressions` greps the new source.
1. **Move the aurora feed** into `aurora`. **Done** (`95793fe5`, host `096dd827`): the package
   builds `aurora-scope-feed`, and the 130-sample output is byte-identical to the Python version.
1. **Clean stale wiring docs**: `repo-stats` header, `check-all-syntax` YAML claim, the two missing
   markdown allowlist paths, `tooling/treefmt.toml` claims about deadnix/statix/shellcheck.

Steps 2–4 are local and safe. Steps 5 and 7 change ownership and need a working session on the
target subsystem; step 6 is done.

## Follow-up (same day)

- `check-osh-syntax.sh` folded into `check-all-syntax.sh` (shell corpus by shebang, pmap);
  `check-absolute-home.sh` and `check-relative-paths.sh` merged into `check-paths.sh`. The suite is
  11 gates, and `all_syntax` also runs for `*.sh`/`*.bash` changes.
- `eval-bench.sh` + baseline and `pending-version.sh` removed; `repo-stats.sh` only prints.
- `check-lan-https.sh` and `repair-rustup-linker.sh` removed too; the Caddy verification is the
  manual 401/200 probe, and the rustup wrapper fix stays documented in the 2026-12-02 note.
- `steam-rct32.sh` moved into `.agent/workflows/gaming-setup.md`; the `rct32-*` recipes are gone.

## Open decisions

- Reconcile the three automounters? Needs a live USB insert to know the current behavior.
- The rollout pair is kept (auto-deploy will return), so no decision is open there.
