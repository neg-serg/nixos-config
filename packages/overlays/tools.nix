{ inputs, ... }:
final: prev:
let
  callPkg = final.neg.functions.callPkg; # shared helper (functions.nix)
  rustSlim = inputs.rust-pkgs.lib.slim;
in
{
  # Bash LSP probes shellcheck when available. Keep the server, but do not pull
  # the Haskell linter and its GHC build dependencies into the system closure.
  bash-language-server = prev.bash-language-server.override {
    shellcheck = prev.emptyDirectory;
  };

  # lazytail: terminal log viewer (ratatui) with live filtering, follow mode and
  # an MCP server. The fork owns the recipe (github:neg-serg/lazytail); it is
  # built against this package set and still rustSlim-wrapped here.
  lazytail = rustSlim (final.callPackage (inputs.lazytail + "/package.nix") { });

  # neg sub-attributes are merged once in packages/overlay.nix — no
  # `(prev.neg or {})` accumulation here (prev is the unmodified base).
  neg = {
    # albumdetails, duf, termeverything and zsh-native-syntax are not defined
    # here: neg-pkgs (applied after this overlay) provides them under the same
    # names, so the local recipes were dead. Deleting them left every drvPath
    # unchanged.
    # OmniRoute is exposed only as a flake package for `nix run` / `nix profile`;
    # its Next.js runtime deliberately stays out of every NixOS system-path. The
    # recipe is neg-pkgs' now (`neg.omniroute`); do not add it back here.
    # The `rust-pkgs` crates are not listed here either: `packages/overlay.nix`
    # merges `final.rustPkgs` into `neg`, so `pkgs.neg.<crate>` already resolves.
    # `pretty_printer` keeps its own entry and its underscore name: the host
    # consumes that name and builds it through `prev` (same crate, other fixpoint).
    pretty_printer = callPkg (inputs.rust-pkgs + "/pretty-printer/package.nix") { }; # coloured ppinfo + vid-info
    rsmetrx = inputs.rsmetrx.packages.${prev.stdenv.hostPlatform.system}.default;
    # Extracted to github:neg-serg/tint, which owns the build and its tests.
    # Its recipe is not a `rust-pkgs` crate, so `packages/overlay.nix` has no
    # `final.rustPkgs.tint` to slim: it is consumed as built, with no wrapper.
    tint = inputs.tint.packages.${prev.stdenv.hostPlatform.system}.default; # Colouriser for CLI output — scanners + per-tool rulesets
    lusty = callPkg (inputs.lusty.outPath) { }; # Native file/buffer picker for Neovim — external repo ~/src/main/@projects/lusty
    # Extracted to github:neg-serg/tgchat-rs, which owns the build and its tests.
    tgchat-rs = inputs.tgchat-rs.packages.${prev.stdenv.hostPlatform.system}.default; # Telegram chat access on a grammers user session (replaces the retired Telethon tgchat)
    # Extracted to github:neg-serg/music-ai-libs, which owns the payloads and
    # their stdlib suite; the launchers render `@MUSIC_AI_LIB@` from this.
    music-ai-libs = callPkg (inputs.music-ai-libs + "/package.nix") { }; # Music-AI payloads (embeddings, CLAP tagging, MTG heads, captioning)
    # Extracted to github:neg-serg/genlc, which owns the crate and its packaging.
    genlc = inputs.genlc.packages.${prev.stdenv.hostPlatform.system}.default; # Genelec SAM monitor control over the GLM USB adapter
    # Extracted to github:neg-serg/telegram-notify, which owns the build and its tests.
    telegram-notify = inputs.telegram-notify.packages.${prev.stdenv.hostPlatform.system}.default; # Rust Telegram notification binaries (calendar, pill, bot, alert scanner/bridge, zfs watch)
    # Extracted to github:neg-serg/sing-box-proxy, which owns the build. The host
    # keeps the user unit, the secrets and the feature flag.
    sing-box-proxy = inputs.sing-box-proxy.packages.${prev.stdenv.hostPlatform.system}.default; # sing-box SOCKS proxy controller (on/off/status/refresh/gen/run)
  };
}
