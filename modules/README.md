# Modules

Dendritic NixOS module tree. Each domain lives in its own directory with a `default.nix` that
auto-imports all sibling `.nix` files and module subdirectories via `neg.importDir`.

```
modules/
├── default.nix          # top-level: imports all domains (list derived from this tree)
├── features/            # features.* declarations, one file per owning domain
├── profiles/            # bundle profiles + profile-option module
└── <domain>/            # one directory per domain
    ├── default.nix      # auto-imports flat modules + submodule dirs
    ├── *.nix            # flat module files
    └── <sub>/           # subdirectory → resolved to <sub>/default.nix
```

## Domains

One directory with a `default.nix` is one domain; the list is read from this tree
(`flake/nixos.nix`, `allDomains`), so the table below is the only hand-kept copy — the `domain_map`
lint gate fails when it drifts from the directories.

| Domain          | Purpose                                                                                       |
| --------------- | --------------------------------------------------------------------------------------------- |
| `appimage`      | AppImage integration — binfmt registration, FHS compat                                        |
| `cli`           | CLI tools — file ops, text processing, networking, compression                                |
| `core`          | Core helpers: `lib.neg`, global `neg.*` options — always imported                             |
| `dev`           | Development — Android, C/C++, Python, Java, editors, git, Unity/Unreal, ROCm                  |
| `documentation` | Man pages, info pages, doc viewers                                                            |
| `emulators`     | Console/system emulators (RetroArch, standalone)                                              |
| `features`      | `features.*` flag declarations — always imported                                              |
| `fonts`         | Fonts — Iosevka (Nerd Font), Pango, fontconfig defaults                                       |
| `fun`           | Fun extras — launchers, terminal toys                                                         |
| `games`         | System-level gaming config (controllers, etc.)                                                |
| `hardware`      | Hardware — GPU (AMD), audio (PipeWire/HSPE), cooling, QMK, udev, USB automount, webcam        |
| `llm`           | Local LLM — Ollama/llama-swap (ROCm), ASR and model services                                  |
| `media`         | Media apps — MPD, aurora/DAW stack, images, video tooling                                     |
| `monitoring`    | System monitoring — Alertmanager, sysstat, vnstat                                             |
| `nix`           | Nix daemon — caches, GC, nix-ld, distributed builds, settings                                 |
| `profiles`      | Bundle profiles (desktop, gaming, dev) and option profiles (debug, performance, security, vm) |
| `secrets`       | sops-nix secrets — pass, pkgs                                                                 |
| `security`      | Hardening — AppArmor, sudo, polkit, the agent rollout switch                                  |
| `servers`       | Services — AdGuard Home, Unbound, Koito, SearXNG, MPD, OpenSSH, Avahi                         |
| `shell`         | Shell — Zsh with plugins, aliases, env vars                                                   |
| `system`        | Core system — boot (systemd-boot), kernel, networking, systemd, users, virtualisation         |
| `text`          | Text — readers/OCR, jq/yq manipulation, notes (zk)                                            |
| `tools`         | Nix tooling — formatters, evaluators, TUIs, custom wraps                                      |
| `torrent`       | BitTorrent — Transmission daemon, rustmission, stig TUI                                       |
| `user`          | User-level via nix-maid — session (Hyprland), apps, CLI, games, GUI, web                      |
| `wine`          | Windows apps via Wine — declarative prefixes and the `wineapps` CLI                           |

## Key sub-structures

### `user/nix-maid/`

User config management — `apps/`, `cli/`, `gui/`, `web/`, `sys/`, `fun/`.

### `system/`

- `boot/` — bootloader, initrd, the recovery UKI on the ESP
- `kernel/` — kernel config, params, sysctls, the SCX scheduler service
- `net/` — NetworkManager, firewall, VPN (WireGuard, sing-box, AmneziaWG), Ceno
- `systemd/` — systemd unit overrides
- `memory/` — zram, the swapfile and OOM-policy services
- `console/` — kmscon on the autovt VTs and the per-TTY log viewers

### `dev/`

- `android/`, `benchmarks/`, `editor/`, `gcc/`, `gdb/`, `git/`, `java/`, `python/`, `pkgs/`,
  `unity/`, `unreal/`
- `craft-anything.nix`, `joern.nix`, `rocm.nix` — on-demand launchers and the ROCm toolchain

### `hardware/`

- `audio/`, `input/`, `io/`, `qmk/`, `udev-rules/`, `usb-automount/`, `video/`, `webcam/`

### `media/`

- `audio/` — MPD, aurora/DAW stack, speech tooling
- `images/` — viewers, editors

## Adding a module

1. Create a `.nix` file or subdirectory with `default.nix` inside the relevant domain.
1. That's it — the domain's `default.nix` auto-imports everything via `neg.importDir`.
1. For a new top-level domain, create the directory with a `default.nix` — the domain list is
   derived from the tree in `flake/nixos.nix`, so there is no list to update.

## Import conventions

- **Domains auto-import via `neg.importDir`** (drop a `.nix` file = it is imported; no
  registration). `includeDirs = true` also imports each subdirectory that carries its own
  `default.nix`; a directory without one is skipped automatically, so data directories need no
  exclusion list. Single-file domains may skip the import entirely — there are no siblings to
  import.
- **Two domains are never filtered out**: `core` (defines `lib.neg`) and `features` (declares
  `config.features.*`). `flake/nixos.nix` pins them in `requiredDomains`, so a host's `domainFilter`
  cannot drop them and fail later as a missing option.
- **Data directories are skipped, not listed**: `user/nix-maid/apps` carries 30+ plugin/asset
  directories that have no `default.nix`; `neg.importDir` ignores them. Add an explicit `exclude`
  only for a regular `.nix` file that must not be imported (e.g. `alkano-aio.nix`,
  `disabled-modules.nix`).
- **Non-module nix data** (cache lists, config data) still lives in `lib/` (e.g. `lib/caches.nix`),
  never in a module directory.
- **Flake-imported exceptions** (`modules/system/disabled-modules.nix`, imported by
  `flake/nixos.nix` outside the domain filter) are excluded explicitly in the domain's `default.nix`
  with a comment — keep such exceptions documented.

## Feature flags

Enable/disable capabilities per host:

```nix
features = {
  gui.enable = true;
  dev.enable = true;
  cli.enable = true;
  games.enable = false;
};
```

Flags are declared in `features/`, one top-level namespace per file, in the file named after that
namespace (`text.nix` → `features.text`, `dev-speed.nix` → `features.devSpeed`). A flag file is
owned by the domain that implements it — `features.emulators` gates `emulators/`, `features.net`
gates `system/net/` — and the flags that belong to no domain have their own file (`gpg.nix`,
`trash-cleanup.nix`). A module gates itself with `lib.mkIf (config.lib.neg.enabled "<flag>")`.

`enabled` is effective: it ANDs the flag with every `.enable` ancestor and the cross-namespace
`requires` / `blockedBy` edges in `lib/feature-requires.nix`. Raw flags stay user intent; do not add
`mkForce` composition or read `config.features.<flag>.enable` directly outside `features/` and
`profiles/`.
