______________________________________________________________________

## description: Theme the pleamar shell from the wallpaper

# Theming

Pleamar's colours come from files, not from a settings dialog: a frozen palette in the tree and a
generated skin in `~/.config/pleamar`.

## What owns colour

- `~/.local/src/nix/pleamar-config/lib/palette.plm` — the frozen palette every scene may use:
  `coal`, `surface`, `ink`, `ink.dim`, `accent`. A change here re-themes everything that does not
  opt into the skin, and it needs a commit.
- `~/.config/pleamar/theme.plm` — **generated**: one `library Skin strict { … }` of `skin.*` values
  sampled from the current wallpaper. Never edited by hand and never managed by Nix; a module that
  makes it read-only is a bug.
- `~/.config/pleamar/theme.mode` — `auto` (default), `light` or `dark`; `auto` follows the
  wallpaper's mean luminance.

The contract behind those files (the names, the two samplers, the atomic write, the tests) is
`~/.local/src/nix/pleamar-config/scripts/theme/README.md`.

## Re-theme from the wallpaper

```bash
pleamar-theme                      # the cached wallpaper
pleamar-theme --wallpaper ~/pic/wall.png
pleamar-theme --accent '#006FCC'   # force the accent only
```

The script takes the wallpaper from `--wallpaper`, else from
`$XDG_CACHE_HOME/pleamar/wallpaper-path`, and rewrites `~/.config/pleamar/theme.plm` atomically. No
wallpaper and no `--accent`/`--from-json` is an error and leaves the previous file alone.

## Runtime behaviour

Pleamar re-reads an imported file when it changes, so rewriting `theme.plm` re-themes every running
scene that imports it — no restart, no signal. The trigger is already wired: `pleamar-theme.service`
(oneshot) seeds `theme.plm` from `theme.default.plm` when absent and runs the pipeline, and the
`pleamar-theme` path unit in `~/.local/src/nix/pleamar-config/modules/shell.nix` starts it when
`~/.cache/pleamar/wallpaper-path` changes. `theme.mode` is read at run time, so a mode change
applies on the next wallpaper change or on an explicit run with `--mode`.

## Verify

```bash
(cd ~/.local/src/nix/pleamar-config && just check)   # every scene still compiles
```
