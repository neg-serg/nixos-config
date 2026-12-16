<div align="center">

# NixOS Config

**Performance-tuned, developer-focused NixOS configuration for `trantor`.**

[![Build Status](https://img.shields.io/badge/build-passing-brightgreen?style=for-the-badge&logo=github)](https://github.com/neg-serg/nixos-config)
[![NixOS](https://img.shields.io/badge/NixOS-26.11-5277C3?style=for-the-badge&logo=nixos&logoColor=white)](https://nixos.org)
[![Hyprland](https://img.shields.io/badge/Hyprland-Dynamic_Tiling-00D9FF?style=for-the-badge&logo=wayland&logoColor=white)](https://hyprland.org)
[![Stars](https://img.shields.io/github/stars/neg-serg/nixos-config?style=for-the-badge&logo=github)](https://github.com/neg-serg/nixos-config/stargazers)

</div>

## Quick Start

```bash
git clone https://github.com/neg-serg/nixos-config /etc/nixos
cd /etc/nixos
just switch-sudo trantor
```

> `just switch-sudo` builds as you (the `aurora` input is private); root only updates
> the profile and activates it. Replace `trantor` with your hostname for another host.

## Highlights

- **Gaming & performance** — CPU isolation (cores 1-3, 16-19), Gamescope presets, VRR/HDR
  wrappers, low-latency tuning.
- **Developer environment** — Rust, C/C++, Python, AI tools and containers, gated by
  feature flags (`features.dev.<lang>.enable`).
- **Desktop** — Hyprland with semantic workspaces, hyprscratch scratchpads and the pleamar
  shell.
- **On-demand apps** — heavy tools stay out of the system closure; `nix-apps` pins their GC
  roots under `~/.local/state/nix-apps` and refreshes them without a rebuild.
- **Modular** — domain modules with `features.*` flags; one directory per domain.
- **Local gates** — `just lint` pre-commit hook, manual `just check`, no CI service.

## Layout

```
flake.nix                 entry point
flake/                    flake parts (host discovery, checks)
hosts/trantor/            host glue: hardware, networking, services
modules/                  NixOS modules by domain; features.* live in modules/features/
modules/user/nix-maid/    home files and the Hyprland session
overlays/                 host package set: domain overlays, slimming, fixes
files/                    static config files, one directory per consumer
lib/                      shared helpers and tests
tooling/                  gates, checks, build helpers, tool configs
secrets/                  SOPS-encrypted secrets
```

## Workflow

`edit → just fmt → just lint → just check → just switch-sudo`

| Command | Purpose |
|---------|---------|
| `just fmt` | Format Nix, shell, Python, Markdown and TOML |
| `just lint` | Lint, syntax and documentation guards (also the pre-commit hook) |
| `just check` | Evaluate flake outputs and build all flake checks |
| `just check-packages` | Build the custom/on-demand package outputs (heavy) |
| `just switch-sudo` | Rebuild and activate; password-gated by the human |
| `just hooks-enable` | Enable repo git hooks (lint + commit-msg scope check) |

Build without switching:

```bash
rom build .#nixosConfigurations.trantor.config.system.build.toplevel -- --out-link result
```

On-demand roots are managed with `nix-apps status`, `nix-apps update [name]` and
`nix-apps clean <name>`, or `just apps`, `just apps-status`, `just apps-update`.

## Docs

| Resource | Contents |
|----------|----------|
| [AGENTS.md](AGENTS.md) | Operating contract, commands, conventions |
| [modules/README.md](modules/README.md) | Domain table: what each module owns |
| [OPTIONS.md](OPTIONS.md) | Feature flags summary |
| [.agent/workflows/](.agent/workflows/) | Step-by-step change recipes |
| [flake/packages.nix](flake/packages.nix) | Flat package set and compositions |
| [overlays/AGENTS.md](overlays/AGENTS.md) | External package repositories |

## License

MIT — see the repository for details.
