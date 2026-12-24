# Tooling

Everything that checks, formats, builds or verifies this repository. The tree is split by kind,
because the three kinds have different readers and different failure modes:

| Directory  | What it holds                                                                      | Read by                                      |
| ---------- | ---------------------------------------------------------------------------------- | -------------------------------------------- |
| `config/`  | configs for third-party tools (treefmt, statix, selene, ruff, black, taplo)        | `just lint`, `nix fmt`, `.nvim.lua`          |
| `checks/`  | the stdlib-only `devchecks` Python package — the repo gates — and its pytest suite | `just lint`, `nix flake check`               |
| `scripts/` | Bash drivers: the lint suite, the eval gate, the FOD seeder, the flake bump        | `just` recipes, user units, the agent switch |

The rule that keeps the split honest: `config/` is data read by someone else's program, `checks/` is
code that encodes this repository's contract, `scripts/` is code that drives the repository's own
build and rollout. A file that fits none of the three belongs to the subsystem it operates, not
here.

## config/

None of these tools searches subdirectories for a config file, so every caller names its path
explicitly. Add a new tool config here together with the command line that names it — in `Justfile`,
`scripts/lint.sh` or `flake/per-system.nix` — or the tool silently falls back to its defaults.

| File             | Read by                                                                                         |
| ---------------- | ----------------------------------------------------------------------------------------------- |
| `treefmt.toml`   | `nix fmt` / `just fmt` — the flake `formatter` copies it and passes `--config-file`             |
| `statix.toml`    | `just lint` — `statix check -c tooling/config/statix.toml`                                      |
| `selene.toml`    | `just lint` — `selene --config tooling/config/selene.toml`                                      |
| `selene-std.yml` | `selene.toml` (`std = "selene-std"`), resolved next to the config file                          |
| `pyproject.toml` | `just lint` (`ruff --config`, `black --config`) and the `black` formatter inside `treefmt.toml` |

Editor integrations that shell out to `ruff` or `selene` (nvim-lint, conform) discover a config by
walking up from the buffer and would see the defaults instead of these files. `.nvim.lua` in the
repo root closes that gap: it passes `--config tooling/config/<file>` to those linters and
formatters, and `nvim-config` loads it through `vim.secure.read()` after a one-time trust prompt.

## checks/

The gates are one stdlib-only Python package, callable as
`python3 -m devchecks <gate> --root <repo>`; `--list` prints the gate names. That shape is
deliberate: the same call works from `just lint`, from a flake-check sandbox where nothing outside
the passed derivations is on `PATH`, and from a throwaway checkout in the pytest suite under
`checks/tests/`.

- A new repo gate belongs here, as a module under `checks/devchecks/gates/` exposing
  `run(repo) -> int`, with tests in `checks/tests/`. A missing tool skips with a notice, never a
  crash.
- The gate implementations encode this tree (domain directories, file layouts, palette pairs), so
  they version with it and are not a reusable package.
- `just lint` runs the whole suite through `scripts/lint.sh`; the flake checks run individual gates
  in a build sandbox (`flake/checks/*-guard.nix`).

## scripts/

Bash drivers for the repository's own operations. Style: `#!/usr/bin/env bash`, `set -euo pipefail`,
non-root-friendly, configurable through flags and environment variables, no hardcoded secrets or
machine-specific paths. A new repo gate is not written here — it goes to `checks/`.

| Script               | Role                                                                                     |
| -------------------- | ---------------------------------------------------------------------------------------- |
| `lint.sh`            | the `just lint` driver: gates concurrently, output replayed in table order               |
| `lib.sh`             | shared `repo_root` and the assertion harness the shell tests use                         |
| `build-toplevel.sh`  | build trantor through the eval gate, assert the realised artifact                        |
| `check-packages.sh`  | build gate for the flake's custom/on-demand package outputs                              |
| `nixos-eval-gate.sh` | memoize the two `nix eval` answers an agent loop asks for (`eval-gate/` holds the seams) |
| `flake-bump-own.sh`  | bump neg's own tack pins, keep the ones that still evaluate, commit .tack                |
| `nix-seed-fods.sh`   | seed missing fixed-output sources through the SOCKS5 proxy                               |

Device tooling that belongs to one device does not live here: the Wellum keymap, its flasher and the
QMK devshell are `github:neg-serg/wellum`, checked out at `~/.local/src/nix/wellum`. The host's
`just wellum*` recipes run that checkout; the flake input pins the revision, and
`~/.local/bin/wellum` is that pinned package.

`scripts/tests/` holds the shell self-tests; the flake checks run them, so a driver that stops
behaving fails `just check` rather than the next rollout.

The eval gate is the artifact gate: the agent switch and the rollout watcher verify a toplevel
through it, and `features.system.rolloutWatch.riskyPaths` lists `tooling/scripts/nixos-eval-gate.sh`
and `tooling/scripts/eval-gate/`. A change there can make the gate accept what it used to refuse,
which is why those two paths are manual-switch territory.
