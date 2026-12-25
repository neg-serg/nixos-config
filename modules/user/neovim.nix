{
  lib,
  pkgs,
  config,
  neg,
  inputs,
  ...
}:
let
  devEnabled = config.lib.neg.enabled "dev";

  # Neovim nightly (0.13.0-dev) instead of stable 0.12.6: guh.nvim needs
  # `vim.async` (~/.local/src/nix/nvim-config/lua/plugins/integration/guh.lua), which
  # only exists after 0.12.6. The flake input pins the exact neovim master rev;
  # wrapNeovim expects the *unwrapped* build and adds the python3/node providers.
  #
  # Pinned nightly (2b3aa42) predates the CVE-2026-152809 fix, so nixpkgs' 0.12
  # backport (ec234193) does not apply. Swap it for the master fix (b7fc4027)
  # until the pin can move past libghostty-vt 1.x.
  neovimUnwrapped =
    (inputs.neovim-nightly.packages.${pkgs.stdenv.hostPlatform.system}.neovim).overrideAttrs
      (old: {
        patches =
          builtins.filter (
            patch: !(lib.hasInfix "ec234193ef0bec3f17ee133a8bf8f32eaa5ff39b" (toString patch))
          ) (old.patches or [ ])
          ++ [
            (pkgs.fetchpatch {
              url = "https://github.com/neovim/neovim/commit/b7fc402744dbd72caac42a146fad15a9367b6ab5.patch";
              hash = "sha256-F7TBfFqm6cV+Joeh+W+Q1YEq2TB4b2UWwlQUIATsPo8=";
            })
          ];
      });
  neovimPackage = pkgs.wrapNeovim neovimUnwrapped {
    viAlias = true;
    vimAlias = true;
    withPython3 = true;
    withNodeJs = true;
    withRuby = false;
    # A switch cannot update variables in already-running DSH processes. Set
    # this in the executable wrapper too, so they stop writing ./nvim.log now.
    extraMakeWrapperArgs = "--set NVIM_LOG_FILE /dev/null";
  };

  # The config is its own repository (github:neg-serg/nvim-config) checked out
  # with the other extracted flakes. Every top-level entry is deployed as a
  # *live* symlink: ~/.config/nvim/<name> points into the working tree, so an
  # edit applies on the next Neovim start instead of a system rebuild (the
  # previous store-copy deployment required one).
  nvimConf = "${config.lib.neg.homeDir}/.local/src/nix/nvim-config";
  # The entry list is static on purpose: flake evaluation is pure, so reading the
  # checkout here (readDir/pathExists on an absolute path) is forbidden. A new
  # top-level entry in the config repository has to be added to this list.
  nvimEntries = [
    ".luarc.json"
    "ftplugin"
    "init.lua"
    "lazy-lock.json"
    "lua"
    "luasnippets"
  ];
  nvimHomeFiles = neg.mkDirLinks ".config/nvim" nvimConf nvimEntries;

  # texlab: a 63 MiB LSP needed only when a LaTeX buffer attaches, so Neovim
  # resolves it from an on-demand launcher instead of the system image.
  onDemand = config.lib.neg.onDemand pkgs;
in
lib.mkIf devEnabled (
  lib.mkMerge [
    {
      environment.sessionVariables = {
        EDITOR = lib.mkOverride 900 "nvim";
        NVIM_APPNAME = "";
        # Neovim falls back to ./nvim.log when its state log is inaccessible
        # (notably inside DSH's file sandbox). Disable the general log; -V
        # remains available for explicit debugging.
        NVIM_LOG_FILE = "/dev/null";
      };
      environment.shellAliases = {
        nvim = "NVIM_APPNAME= nvim";
        vim = "NVIM_APPNAME= nvim";
        vi = "NVIM_APPNAME= nvim";
      };

      environment.systemPackages = [
        neovimPackage # Neovim nightly with providers and stateless general logging
        pkgs.neovim-remote # nvr: control neovim from external tools
        (pkgs.makeDesktopItem {
          name = "neovim";
          desktopName = "Neovim";
          genericName = "Text Editor";
          exec = "env NVIM_APPNAME= nvim %F";
          icon = "nvim";
          terminal = true;
          categories = [
            "Utility"
            "TextEditor"
          ];
          mimeTypes = [
            "text/english"
            "text/plain"
            "text/x-makefile"
            "text/x-c++hdr"
            "text/x-c++src"
            "text/x-chdr"
            "text/x-csrc"
            "text/x-moc"
            "text/x-pascal"
            "text/x-tcl"
            "text/x-tex"
            "application/x-shellscript"
            "text/x-c"
            "text/x-c++"
          ];
        })
        # Search backends for snacks pickers
        pkgs.ripgrep # project-wide search backend (snacks grep)
        pkgs.fd # fast file finder (snacks files picker)

        # LSP servers — via nixpkgs, not Mason (Mason binaries break on NixOS:
        # ELF binaries lack /lib64/ld-linux, npm shebangs lack /usr/bin/env).
        # Language-scoped servers are not installed system-wide; they come from
        # the devshell for that language: marksman/lemminx from the default
        # shell (flake/devshells/base.nix), clangd/CMake from `cpp`,
        # rust-analyzer from `rust`, delve from `tools`.
        # What stays below is needed in every session or is fetched on first
        # use, whatever the project.
        (onDemand {
          name = "texlab";
          attr = "texlab";
        }) # LaTeX (VimTeX), built on first use; the toolchain lives in the `latex` devshell
        pkgs.lua-language-server # Lua
        pkgs.bash-language-server # Bash
        pkgs.pyright # Python
        (onDemand {
          name = "typescript-language-server";
          attr = "typescript-language-server";
        }) # TypeScript/JavaScript LSP, built on first use
        (onDemand {
          name = "vscode-json-language-server";
          attr = "vscode-langservers-extracted";
          aliases = [
            "vscode-css-language-server"
            "vscode-eslint-language-server"
            "vscode-html-language-server"
          ];
        }) # CSS + HTML + JSON + ESLint LSP servers, built on first use
        pkgs.taplo # TOML
        pkgs.just-lsp # Justfiles
        pkgs.autotools-language-server # Autotools/Make
        pkgs.yaml-language-server # YAML
        pkgs.nil # Nix (fast LSP with built-in nixpkgs docs)
        (onDemand {
          name = "docker-language-server";
          attr = "docker-language-server";
        }) # Dockerfile LSP, built on first use
        # CMake LSP/formatter live in the `cpp` devshell together with CMake.
        pkgs.systemd-lsp # Systemd unit LSP

        # Treesitter: the main branch of nvim-treesitter builds parsers with the
        # CLI (`require('nvim-treesitter').install{...}`); without it no parser
        # is ever installed
        pkgs.tree-sitter # tree-sitter-cli equivalent in nixpkgs

        # Formatters/linters (for conform.nvim and nvim-lint)
        (onDemand {
          name = "prettierd";
          attr = "prettierd";
        }) # JS/TS/CSS/HTML/JSON/YAML formatter for conform.nvim, built on first save
        pkgs.ruff # Python formatter + linter
        pkgs.shfmt # Shell formatter
        pkgs.stylua # Lua formatter
        pkgs.selene # Lua linter (blazing fast, Rust)
        pkgs.yamllint # YAML linter
        pkgs.black # Python formatter (conform.nvim + just lint)
        pkgs.luajit # Lua syntax checker (just lint)

        # DAP debug adapters (nvim-dap) + lazygit (Snacks.lazygit)
        # lldb/lldb-dap live in the `cpp` devshell; Rust work already uses
        # codelldb from the `rust` devshell.
        # delve (Go DAP adapter) is provided by the `tools` devshell.
        ((pkgs.python3.withPackages (ps: [ ps.debugpy ])).overrideAttrs (o: {
          meta = (o.meta or { }) // {
            priority = 1;
          }; # wins PATH over plain python3 so `python3 -m debugpy.adapter` works
        })) # Python DAP adapter (nvim-dap)
        (onDemand {
          name = "lazygit";
          attr = "lazygit";
        }) # Git TUI for Snacks.lazygit bindings, built on first use
      ];
    }
    (neg.mkHomeFiles nvimHomeFiles)
    {
      # Remove old nvim config symlinks before nix-maid activation deploys the
      # per-entry symlink tree (the whole-dir symlink becomes a real dir, and the
      # entry sources moved from the store to the nvim-config checkout).
      systemd.user.services.nvim-cleanup-symlink = {
        description = "Remove old nvim config symlinks before nix-maid activation";
        before = [ "maid-activation.service" ];
        wantedBy = [ "maid-activation.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "nvim-cleanup-symlink" ''
            nvim_dir="$HOME/.config/nvim"
            if [ -L "$nvim_dir" ]; then
              rm -f "$nvim_dir" 2>/dev/null || true
            elif [ -d "$nvim_dir" ]; then
              find "$nvim_dir" -maxdepth 1 -type l -delete 2>/dev/null || true
            fi
            rm -rf "$HOME/.local/state/nix-maid/static/.config/nvim" 2>/dev/null || true
            # Pure flake evaluation cannot see the checkout, so a missing one
            # would only surface as dangling links: say it here instead.
            if [ ! -d ${lib.escapeShellArg nvimConf} ]; then
              echo "nvim config checkout missing at ${nvimConf}: clone github:neg-serg/nvim-config" >&2
            fi
          '';
        };
      };
    }
  ]
)
