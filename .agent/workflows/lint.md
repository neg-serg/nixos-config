______________________________________________________________________

## description: Run linting and fix issues

# Linting

## Quick Check

```bash
just check   # Run all checks
just lint    # Run linters only
just fmt     # Format code
```

## Knobs

`just lint` is `tooling/scripts/lint.sh`: the gates run concurrently and their output is replayed in
a fixed order, so a green run still reads top-to-bottom. Four knobs, all environment variables:

- `LINT_JOBS` — gates in flight (default `nproc`);
- `PMAP_JOBS` — worker count for the `all_syntax` file fan-out (default `LINT_JOBS/2`, clamped to
  2..16);
- `LINT_TIMING=1` — append each gate's wall time to the report, in table order. Use it to find the
  slow gate instead of guessing;
- `LINT_COLOR=always|never` — force the colour decision. The default is decided once per run, from
  the suite's own stdout: coloured on a terminal, plain into a pipe or a file, and off whenever
  `NO_COLOR` is set. An explicit `LINT_COLOR=always` wins over `NO_COLOR`; a gate's tools are told
  the same thing with their own flags (`ruff --color`, `taplo --colors`, `selene --color`), because
  their output is captured to a file and replayed afterwards. `black` colours only its `--diff` and
  `statix` always emits SGR, so those two ignore the knob.

Formatting is not checked for Nix, shell or Markdown by `just lint` — run `just fmt`; the `python`
gate does run `black --check` and `ruff check`.

A failure is reported per gate and does not cancel the others; the summary names the failed gates
and the exit status is 1. To reproduce one gate in isolation or force a serial run:

```bash
LINT_JOBS=1 bash tooling/scripts/lint.sh                 # one gate at a time
PYTHONPATH=tooling/checks python3 -m devchecks all-syntax   # a single gate
PYTHONPATH=tooling/checks python3 -m devchecks --list       # the gate names
```

## Available Checks

| Gate                | Description                                                            |
| ------------------- | ---------------------------------------------------------------------- |
| `nix`               | `statix`, `deadnix` and the `guards` repo anti-pattern checks          |
| `python`            | `ruff check` and `black --check`                                       |
| `toml`              | `taplo lint`                                                           |
| `lua`               | `selene` on `files/gui` and `files/mpv`                                |
| `hyprland_vars`     | Hyprland variable definitions                                          |
| `paths`             | repo-root path chains and absolute home-path guard                     |
| `doc_links`         | Markdown relative-link guard                                           |
| `domain_map`        | `modules/README.md` vs domain directories                              |
| `markdown_language` | English-only Markdown policy                                           |
| `all_syntax`        | Lua, JS, JSON/JSONC, TOML, CSS brace shape and shell (`osh -n`) syntax |
| `annotations`       | inline package annotations in `modules/`                               |
| `devchecks`         | pytest suite for the gate implementations (needs `pytest`)             |

## Fix Common Issues

### Nix formatting:

```bash
just fmt
```

### Python formatting:

```bash
black --line-length 79 file.py
```

### Shell script issues:

- `all_syntax` runs `osh -n`; fix any syntax error it reports
- Prefer `"$var"` quoting and `[[ ]]` over `[ ]`

## Pre-commit Hooks

`just hooks-enable` installs the hooks; pre-commit runs `just lint --changed`.

## Package Annotations

All packages need comments:

```nix
pkgs.ripgrep  # Fast grep alternative for code search
```
