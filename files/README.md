# Files

Static configuration and data files the modules copy, link or read: home files through
`neg.mkHomeFiles`, system files through `config.lib.neg.path "files/…"`, build inputs (patches,
vendored sources) for `packages/`.

## Layout rule

One directory per consumer, named after what it configures:

- **app** — one program owns every file in the directory (`mpv/`, `kitty/`, `amfora/`, `tig/`,
  `vdirsyncer/`). The consumer is obvious from the name.
- **subsystem** — files several apps reach through one subsystem (`gui/`, `shell/`, `media/`,
  `net/`, `hardware/`, `firmware/`, `patches/`, `sources/`, `vale/`).

There are no buckets named after the *kind* of file (`config/`, `cli/`): they gave a new file two
equally valid homes. `files/config/*` and `files/cli/*` were drained into app and subsystem
directories — put a new file next to the module that consumes it.

## Directories

| Directory         | What it holds                                                 |
| ----------------- | ------------------------------------------------------------- |
| `amfora/`         | Gemini browser config                                         |
| `fastfetch/`      | fastfetch config, logos and fetch scripts                     |
| `firmware/`       | panel EDID override, MediaTek BT firmware blob                |
| `git/`            | global gitignore                                              |
| `gui/`            | Hyprland, MangoHud and Vicinae extension configs              |
| `hardware/`       | QMK keymap sources, udev rules, kanata remap config           |
| `herdr/`          | Herdr workspace-manager config and its dsh plugin             |
| `hyprwhspr/`      | whisper.cpp dictation config                                  |
| `khal/`           | khal calendar config template (`@TIMEZONE@`)                  |
| `kitty/`          | kitty terminal config, palettes and kittens                   |
| `lazytail/`       | lazytail config and theme                                     |
| `mbsync/`         | mbsync account config template                                |
| `media/`          | PipeWire/WirePlumber drop-ins, RME routing, aurora scope feed |
| `menu-search/`    | window-class table for the menu search                        |
| `mpv/`            | mpv config and script options                                 |
| `neru/`           | neru config                                                   |
| `net/`            | firewall helper script and zapret2 nftables rules             |
| `patches/`        | patches applied by `packages/overlays/`                       |
| `rustmission/`    | rustmission TUI config                                        |
| `shell/`          | zsh/bash startup, inputrc, palette tables, btop theme         |
| `sources/`        | vendored tarballs referenced as path literals by the overlays |
| `tig/`            | tig config                                                    |
| `tint/`           | tint config                                                   |
| `transmission/`   | Transmission daemon settings and bandwidth groups             |
| `vale/`           | vendored Google prose style for `just lint`                   |
| `vdirsyncer/`     | vdirsyncer calendar/contact sync template                     |
| `vivaldi/`        | Vivaldi browser settings                                      |
| `vivaldi-newtab/` | custom new-tab page                                           |

The root holds `surfingkeys.js` (hand-written SurfingKeys config) and this README.

## Usage

```nix
# home file (nix-maid)
".config/amfora".source = config.lib.neg.live "files/amfora";

# system file
settings = builtins.readFile (config.lib.neg.path "files/transmission/settings.json");
```

## See Also

- `modules/user/nix-maid/` — nix-maid modules that link these files into `$HOME`.
- The pleamar shell tree moved to `github:neg-serg/pleamar-config`; there is no `files/pleamar/`
  here any more.
