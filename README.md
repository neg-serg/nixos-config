<div align="center">

```
███╗   ██╗██╗██╗  ██╗ ██████╗ ███████╗    ██████╗ ██████╗ ███╗   ██╗███████╗██╗ ██████╗ 
████╗  ██║██║╚██╗██╔╝██╔═══██╗██╔════╝   ██╔════╝██╔═══██╗████╗  ██║██╔════╝██║██╔════╝ 
██╔██╗ ██║██║ ╚███╔╝ ██║   ██║███████╗   ██║     ██║   ██║██╔██╗ ██║█████╗  ██║██║  ███╗
██║╚██╗██║██║ ██╔██╗ ██║   ██║╚════██║   ██║     ██║   ██║██║╚██╗██║██╔══╝  ██║██║   ██║
██║ ╚████║██║██╔╝ ██╗╚██████╔╝███████║   ╚██████╗╚██████╔╝██║ ╚████║██║     ██║╚██████╔╝
╚═╝  ╚═══╝╚═╝╚═╝  ╚═╝ ╚═════╝ ╚══════╝    ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝     ╚═╝ ╚═════╝ 
```

### 🚀 A Comprehensive, Modular NixOS Configuration
**Performance-Tuned • Developer-Focused • Gaming-Optimized**

[![Build Status](https://img.shields.io/badge/build-passing-brightgreen?style=for-the-badge&logo=github)](https://github.com/neg-serg/nixos-config)
[![NixOS](https://img.shields.io/badge/NixOS-26.11-5277C3?style=for-the-badge&logo=nixos&logoColor=white)](https://nixos.org)
[![Hyprland](https://img.shields.io/badge/Hyprland-Dynamic_Tiling-00D9FF?style=for-the-badge&logo=wayland&logoColor=white)](https://hyprland.org)
[![Stars](https://img.shields.io/github/stars/neg-serg/nixos-config?style=for-the-badge&logo=github)](https://github.com/neg-serg/nixos-config/stargazers)

---

</div>

## 📖 Table of Contents

- [✨ Highlights](#-highlights)
- [🚀 Quick Start](#-quick-start)
- [🏗️ Architecture](#-architecture)
- [🎯 Key Features](#-key-features)
- [🗂️ Module Categories](#-module-categories)
- [🔧 Development Workflow](#-development-workflow)
- [🎮 Gaming Setup](#-gaming-setup)
- [🗃️ File Management](#-file-management)
- [🌐 Hyprland Configuration](#-hyprland-configuration)
- [🛠️ Custom Packages](#-custom-packages)
- [📚 Documentation](#-documentation)
- [🤝 Contributing](#-contributing)

---

## ✨ Highlights

> [!TIP]
> **New to NixOS?** Start with [AGENTS.md](AGENTS.md) and the step-by-step recipes in [`.agent/workflows/`](.agent/workflows/).

🎯 **What makes this configuration special:**

- 🚄 **Blazingly Fast Builds** - Optimized evaluation with pinned inputs, eval-cache and the eval-gate
- 🎮 **Gaming-First Design** - CPU isolation, low-latency optimizations, VRR support
- 🔧 **Developer Paradise** - Multi-language support (Rust, C++, Python), AI tools
- 🎨 **Beautiful Hyprland** - semantic workspaces on hy3, scratchpads, custom pleamar shell
- 📦 **On-Demand Packages** - stock tools exposed as flake attrs, built by a launcher on first use instead of sitting in the system closure
- 🧩 **Modular Architecture** - domain modules with feature flags
- 🔄 **Local Gates** - pre-commit hook (`just lint`), manual `just check` (`nix flake check -L`) and `just check-packages`; no CI service runs this repo

---

## 🚀 Quick Start

```bash
# 1️⃣ Clone the repository
git clone https://github.com/neg-serg/nixos-config /etc/nixos
cd /etc/nixos

# 2️⃣ Build and switch: the build runs as you (the flake's aurora input is
# private), root only updates the profile and activates it
just switch-sudo trantor
```

> [!NOTE]
> Replace `trantor` with your hostname if you're setting up a different machine.

---

## 🏗️ Architecture

```mermaid
graph TB
    subgraph "🎯 Entry Point"
        A[flake.nix]
    end
    
    subgraph "🖥️ Host Configuration"
        B[hosts/trantor]
    end
    
    subgraph "📦 System Modules"
        C[modules/features]
        D[modules/cli]
        E[modules/dev]
        F[modules/user]
        G[modules/servers]
    end
    
    subgraph "👤 User Configuration"
        H[modules/user/nix-maid]
        I[Hyprland Config]
        J[pleamar Shell]
    end
    
    subgraph "🎁 Host Package Set"
        K[overlays/default.nix]
        L[rust-pkgs input]
        M[nixos-pkgs input]
    end
    
    A --> B
    B --> C
    B --> D
    B --> E
    B --> F
    B --> G
    H --> I
    H --> J
    C -.feature flags.-> D
    C -.feature flags.-> E
    K --> L
    K --> M
    
    style A fill:#5277C3,color:#fff
    style B fill:#00D9FF,color:#000
    style H fill:#FF6B35,color:#fff
    style K fill:#4CAF50,color:#fff
```

### 🔄 Build Flow

```mermaid
flowchart LR
    A[📝 Edit Config] --> B[🎨 just fmt]
    B --> C[🔎 just lint / pre-commit]
    C --> D[✅ just check]
    D --> E[📦 just check-packages when packages change]
    E --> F[🚀 just switch-sudo by human]

    style A fill:#5277C3,color:#fff
    style F fill:#4CAF50,color:#fff
```

---

## 🎯 Key Features

<details open>
<summary><h3>🎮 Performance & Gaming</h3></summary>

- ⚡ **CPU Isolation** - Dedicated cores (1-3,16-19) for gaming
- 🎯 **Custom Launch Scripts** - `game` (Rust): CPU isolation + gamescope presets
- 🚀 **Low-Latency Optimizations** - Kernel parameters, scheduler tweaks
- 🖥️ **VRR Support** - Variable Refresh Rate via Gamescope
- 🎪 **Immediate Mode** - For competitive games (CS2, osu!)

> [!TIP]
> **Steam Launch Options Example:**
> ```bash
> GAME_PIN_CPUSET=1-3,16-19 MANGOHUD=1 game-run gamescope -f --adaptive-sync -- %command%
> ```

</details>

<details>
<summary><h3>🔧 Development Environment</h3></summary>

**Languages & Tools:**
- 🦀 **Rust** - rustup, rust-analyzer, clippy, rustfmt
- ⚙️ **C/C++** - GCC, Clang, CMake, Ninja, LLDB
- 🐍 **Python** - Multiple versions, LSP, utilities
- 🤖 **AI/LLM** - Google Antigravity (optional), Codex integration
- ☁️ **IaC** - Terraform/OpenTofu support
- 🐳 **Containers** - Docker, Podman

> [!NOTE]
> Enable/disable languages via feature flags, e.g., `features.dev.rust.enable = true;`

</details>

<details>
<summary><h3>🪟 Window Management</h3></summary>

- 🎨 **Hyprland** - Dynamic tiling Wayland compositor

- 📐 **20 Workspaces** - Semantic routing (term, web, dev, games, etc.)
- 💾 **Scratchpads** - Telegram, Mail, Torrents, Teardown, Rebuild
- 🎛️ **pleamar Shell** - Custom status bar, panels and toasts with system info

</details>

<details>
<summary><h3>🎵 Media Stack</h3></summary>

- 🎵 **MPD** - Music Player Daemon + client (mpc)
- ⬇️ **Transmission** - Torrent client + rustmission TUI
- 🎨 **AI Upscaling** - Real-time video enhancement (optional)
- 🔊 **PipeWire** - Modern audio server

</details>

---

## 🗂️ Repository Structure

```
📦 nixos-config/
├── 📄 flake.nix                      # 🎯 Flake entry point
├── 📂 flake/                         # 🧩 Flake parts (import-tree walker)
├── 📂 hosts/
│   └── 📁 trantor/                   # 🖥️ Host glue: hardware, networking, policy, notify units
├── 📂 modules/                       # 🧩 NixOS modules: one directory per domain
│   ├── 📁 features/                  # ⚙️ features.* declarations (file = owning domain)
│   ├── 📁 profiles/                  # 🎛️ Bundle and option profiles
│   ├── 📁 system/                    # 🔧 boot/, kernel/, net/, memory/, console/
│   ├── 📁 user/nix-maid/             # 👤 Home files and the Hyprland session
│   └── ...                           # 📚 domain table: modules/README.md
├── 📂 overlays/                      # 🎁 Host package set: domain overlays, slimming, fixes
├── 📂 files/                         # 📝 Static config files (one directory per consumer)
├── 📂 lib/                           # 🧰 Shared helpers and their tests
├── 📂 tooling/                       # 🛠️ Gates, checks, build helpers and tool configs
└── 📂 secrets/                       # 🔑 SOPS-encrypted secrets
```

---

## 🗂️ Module Categories

One directory under `modules/` is one domain, and the list is derived from the tree: the
authoritative table of what each domain owns is [`modules/README.md`](modules/README.md).
Feature flags are declared in `modules/features/` and summarised in [`OPTIONS.md`](OPTIONS.md).

---

## 🔧 Development Workflow

### 🏃 Quick Commands

```bash
# 🐚 Enter development shell with all tools
nix develop

# 🎨 Format all code (nixfmt/treefmt)
just fmt

# 🔍 Lint, then run the flake checks
just lint
just check

# 📦 Build the custom/on-demand package outputs (heavy; after package/pin changes)
just check-packages

# 🏗️ Build without switching (builds as you; root cannot fetch the private aurora input)
rom build .#nixosConfigurations.trantor.config.system.build.toplevel -- --out-link result

# 🚀 Rebuild and switch (password-gated; `just deploy` requires agentSwitch on)
just switch-sudo

# 🪝 Enable repo git hooks (lint + commit-msg scope check)
just hooks-enable
```

### 📦 On-demand Apps (GC Roots)

Heavy apps stay out of the system closure: `lib/on-demand-app.nix` builds the
flake attr on first use and pins the resulting store path to a GC root under
`~/.local/state/nix-apps` (per user) or `/var/lib/nix-apps` (system services).
The `nix-apps` CLI maintains those pins, so an app can be refreshed without
waiting for its next launch:

```bash
nix-apps status        # which roots went stale after `just update`
nix-apps update        # re-point every managed root
nix-apps update vivaldi
nix-apps clean renoise # drop the pin; the store path survives until GC
```

`just apps`, `just apps-status` and `just apps-update` wrap the same commands.

### 🔄 Local Gates (no CI service)

> [!IMPORTANT]
> The pre-commit hook runs `just lint --changed`; `just check` (`nix flake check -L`) is the manual
> flake gate of record, and no CI service runs this repo.
>
> `just check` evaluates the on-demand package outputs but does not build them;
> `just check-packages` is the explicit build gate for those packages (heavy, so
> it is not part of `just check`).

```mermaid
flowchart LR
    A[📝 Edit] --> B[just lint / pre-commit]
    B --> C[just check]
    C --> D[just check-packages when packages change]
    D --> E[just switch-sudo by human]

    style A fill:#5277C3,color:#fff
    style E fill:#4CAF50,color:#fff
```

**Local checks:**

- `just lint` — `statix`/`deadnix`/`guards`, `ruff`/`black --check`, `taplo`, `selene`, Hyprland vars, path/doc-link/domain-map/markdown-language guards, Lua/JS/JSON/TOML/CSS-brace/shell syntax (`osh -n`), package annotations, and the `devchecks` test suite when `pytest` is available.
- `just check` — evaluates every flake output and builds all 24 flake checks (`nix flake check -L`); run it manually.
- `just check-packages` — builds the custom/on-demand package outputs.
- `just fmt` — formats with nixfmt, shfmt, black, mdformat and taplo; `just lint` checks Python formatting only.

---

## 🎮 Gaming Setup

### ⚡ CPU Isolation Architecture

> [!TIP]
> **Pro Tip:** Reserve specific CPU cores for gaming to eliminate system interrupts!

```mermaid
graph TB
    subgraph "🖥️ CPU Core Layout"
        subgraph "🏠 Housekeeping Cores (24 threads)"
            A[Core 4-15]
            B[Core 20-31]
        end
        subgraph "🎮 Gaming Cores ISOLATED (8 threads)"
            C[Core 1-3]
            D[Core 16-19]
        end
    end
    
    G[System Services] --> A
    G --> B
    H[🎮 Games] --> C
    H --> D
    
    style C fill:#4CAF50,color:#fff
    style D fill:#4CAF50,color:#fff
    style H fill:#FF6B35,color:#fff
```

### 🚀 Launch Wrappers

```bash
# 🎯 Basic CPU pinning
game-run %command%

# 🖥️ With Gamescope (VRR + adaptive sync)
game-run gamescope -f --adaptive-sync -- %command%

# ⚡ Performance preset (low latency)
gamescope-perf %command%

# 🎨 Quality preset (visual fidelity)
gamescope-quality %command%

# 🌈 HDR support
gamescope-hdr %command%
```

> [!NOTE]
> **Steam Launch Options Example (Competitive FPS):**
> ```bash
> GAME_PIN_CPUSET=1-3,16-19 MANGOHUD=1 game-run gamescope -f --adaptive-sync -- %command%
> ```

### 🎛️ Environment Variables

| Variable | Purpose | Example |
|----------|---------|---------|
| `GAME_PIN_CPUSET` | Override CPU cores | `1-3,16-19` |
| `GAME_RUN_USE_GAMEMODE` | Toggle gamemode | `0` or `1` |
| `MANGOHUD` | Performance overlay | `1` |

---

## 🗃️ File Management

**yazi** is the file manager: a keyboard-first terminal TUI. It opens in kitty, and
`inode/directory` resolves to the `Yazi` desktop entry, so "Open" in any file chooser lands
there too.

| Entry point | Where it lands |
|-------------|----------------|
| `y` | yazi at the current directory; `q` puts the shell in the directory you left, `Q` stays put |
| `yazi` / `ya` | the binary itself (on-demand launcher, built on first call) |
| "Open" on a folder | `kitty yazi <folder>` via `~/.local/share/applications/yazi.desktop` |
| nvim `,l` / `,fb` | yazi at the current file's directory |
| nvim `,fB` | yazi at the project root |
| nvim `,C` / `,fm` / `ee` / `_` | yazi at the working directory |
| inside yazi `C-v` / `C-x` / `C-t` | open the selection in a vertical/horizontal split or a tab |

Stock yazi keys work, and `~` inside yazi opens the help with these descriptions. The only
deviations from stock are the file-manager keymap in `modules/user/nix-maid/cli/yazi.nix`:

| Key | Action |
|-----|--------|
| `d` / `D` / `X` | cut / trash without confirmation / delete permanently (stock `x` also cuts; stock `D` moved to `X`) |
| `f` / `g f` | open `$SHELL` here / filter files (stock filter moved off `f`) |
| `p` | smart paste: into the hovered directory when one is hovered |
| `g p` / `g r` | reveal the file on the clipboard / jump to the git root |
| `<C-q>` | close the current tab |
| `<C-n>` / `<C-p>` / `<C-e>` | next / previous / last file (emacs) |

Russian-layout duplicates of `j k h l gg d p g r g p` come from `lib/ru-keys.nix`. The
config lives in `~/.config/yazi/{yazi,keymap,theme}.toml`.

Other file managers in the closure, for different jobs:

- **sonda** (`features.gui.sonda`, enabled on trantor) — GUI file manager whose search reads
  file contents (EmbeddingGemma 2 on llama.cpp). `sonda` opens the window; the first
  `sonda setup` downloads 865 MB of models.
- **elio** — three-pane terminal file manager, installed as an alternative TUI; nothing points
  to it by default (`elio` runs it).

---

## 🌐 Hyprland Configuration

### 📐 20 Workspaces

<div align="center">

| ID | Name | Icon | Purpose |
|----|------|------|---------|
| 1 | 𐌰:term | 💻 | Terminal |
| 2 | 𐌱:web | 🌐 | Web browsing |
| 3 | 𐌲:dev | 🔧 | Development |
| 4 | 𐌸:games | 🎮 | Gaming |
| 5 | 𐌳:doc | 📄 | Documents |
| 6 | 𐌵:vid | 📹 | Video |
| 7 | 𐌶:obs | 🎥 | OBS Studio |
| 8 | 𐌷:pic | 🖼️ | Pictures |
| 9 | 𐌺:vm | 💿 | Virtual Machines |
| 10 | 𐌻:wine | 🍷 | Wine/Proton |
| 11 | 𐌹:unity | 🕹️ | Unity Hub/Editor |
| 12 | 𐌽:daw | 🎹 | DAW |
| 13 | 𐌾:dw | 📊 | Data/DWM |
| 14 | 𐌿:keyboard | ⌨️ | Keyboard tools |
| 15 | 𐍀:im | 💬 | Instant Messaging |
| 16 | 𐍁:remote | 🖥️ | Remote Desktop |
| 17 | Ⲣ:notes | 📝 | Notes |
| 18 | 𐍆:vital | 🎛️ | Vital synth |
| 19 | 𐍇:rack | 🧩 | VCV Rack |
| 20 | 𐍈:photo | 📷 | PhotoCraft editor |

</div>

### 💾 Hyprscratch Scratchpads

Quick-access overlays for common applications:

| Scratchpad | App | Keybind | Size |
|------------|-----|---------|------|
| 💬 **im** | Telegram | `Super+E` | 30% × full height (right edge) |
| 📬 **mail** | neomutt | — (class rule only) | 50% × 50% (centered) |
| ⬇️ **torrment** | Rustmission | `Super+T` | 98% × 40% (top-left) |
| 📊 **teardown** | btop, plus the live dmesg log in a lazytail tab | `Super+D` | 98% × 50% (top-left) |
| 🔁 **rebuild** | `just deploy` | `Super+Shift+N` | 98% × 50% (top-left) |

The rebuild scratchpad runs `just deploy`, the polkit path; it fails while
`features.security.agentSwitch` is off — use `just switch-sudo` from a terminal instead.

`Super+Shift+H` hides all scratchpads. Every row mirrors the class match, bind and window rule in
`files/gui/hypr/hyprland.lua`; there is no Discord/Vesktop scratchpad.

---

## 🛠️ Custom Packages

The flake exports a flat package set (see [`flake/packages.nix`](flake/packages.nix)), and it
mixes three different things:

- **On-demand roots** named after stock nixpkgs packages (`.#gh`, `.#yazi`, `.#wine`, …). No
  recipe lives here: the attr exists so a module launcher can `nix build .#<attr>` on first use and
  register a GC root, keeping that closure out of every system generation.
- **Own packages** re-exported as `pkgs.neg.*`. Their recipes sit in the `neg-pkgs` input, not in
  this tree; [`overlays/AGENTS.md`](overlays/AGENTS.md) plus the own pins in
  [`.tack/pins.toml`](.tack/pins.toml) are the authoritative list of those repositories.
- **Compositions** assembled here: `speech-stack`, `fastfetch` (ZFS-enabled), `stable-diffusion-cpp`
  (Vulkan), `hyprcapture` and `telegram-desktop-proxy`.

To add one, follow [`add-custom-package.md`](.agent/workflows/add-custom-package.md).

---

## 📚 Documentation

| Resource | Description |
|----------|-------------|
| 📖 [Workflows](.agent/workflows/) | Step-by-step change recipes |
| 💬 [Package Annotations](modules/) | Inline comments |
| 🔧 [Tooling](tooling/) | Gates, checks and the build helpers |

---

## 🤝 Contributing

> [!IMPORTANT]
> This is a personal configuration, but contributions are welcome!

### 📝 Guidelines

1. 🍴 Fork the repository
2. 🌿 Create a feature branch
3. ✏️ Make your changes
4. ✅ Run `just check` to verify
5. 📬 Submit a pull request

### 🎨 Code Style

- ✅ Use `nixfmt` for formatting
- ✅ Follow existing patterns
- ✅ Test thoroughly before submitting

---

## 📜 License

This configuration is available under the **MIT License**.

---

## 🙏 Acknowledgments

<div align="center">

**Built with amazing open-source technologies**

[![NixOS](https://img.shields.io/badge/NixOS-5277C3?style=for-the-badge&logo=nixos&logoColor=white)](https://nixos.org)
[![Hyprland](https://img.shields.io/badge/Hyprland-00D9FF?style=for-the-badge&logo=wayland&logoColor=black)](https://hyprland.org)
[![Rust](https://img.shields.io/badge/Rust-000000?style=for-the-badge&logo=rust&logoColor=white)](https://rust-lang.org)

Special thanks to:
- 🎯 [NixOS](https://nixos.org) - The reproducible Linux distribution
- 🌊 [Hyprland](https://hyprland.org) - Dynamic tiling Wayland compositor
- 👥 [nix-community](https://github.com/nix-community) - Tools and libraries

</div>

---

<div align="center">

### 🌟 Star this repo if you find it useful!

**Last Updated:** December 2026 • **Version:** 26.11

Made with ❤️ and ☕ by [neg-serg](https://github.com/neg-serg)

</div>
