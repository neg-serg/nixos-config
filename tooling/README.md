# Tooling

Configuration for the tools that check and format this repository. It lives here, not in the repo
root: the root listing is the first thing a reader sees, and five tool configs were the noisiest
part of it.

| File             | Read by                                                                                         |
| ---------------- | ----------------------------------------------------------------------------------------------- |
| `treefmt.toml`   | `nix fmt` / `just fmt` — the flake `formatter` copies it and passes `--config-file`             |
| `statix.toml`    | `just lint` — `statix check -c tooling/statix.toml`                                             |
| `selene.toml`    | `just lint` — `selene --config tooling/selene.toml`                                             |
| `selene-std.yml` | `selene.toml` (`std = "selene-std"`), resolved next to the config file                          |
| `pyproject.toml` | `just lint` (`ruff --config`, `black --config`) and the `black` formatter inside `treefmt.toml` |

None of these tools searches subdirectories for a config file, so every caller names its path
explicitly. Add a new tool config here together with the command line that names it — in `Justfile`,
`scripts/dev/lint.sh` or `flake/per-system.nix` — or the tool silently falls back to its defaults.

Editor integrations that shell out to `ruff` or `selene` (nvim-lint, conform) discover a config by
walking up from the buffer and would see the defaults instead of these files. `.nvim.lua` in the
repo root closes that gap: it passes `--config tooling/<file>` to those linters and formatters, and
`nvim-config` loads it through `vim.secure.read()` after a one-time trust prompt.
