{ inputs, ... }:
final: prev:
let
  callPkg = final.neg.functions.callPkg; # shared helper (functions.nix)
  pkg = final.neg.functions.pkg; # name → packages/<name>, no relative repo-root paths
in
{
  # mprime (Prime95): the source zip on download.mersenne.ca / mersenne.org is
  # region-blocked (the fetcher gets a stub page instead of the zip), so it is
  # republished in the public nixos-sources v1 release and pinned by hash (see
  # the vendored-tarball note in overlays/vendored-sources.nix).
  mprime = prev.mprime.overrideAttrs (old: {
    # The stock package uses fetchzip (which unpacks during fetch); with a
    # plain zip fetch the generic unpackPhase needs unzip in nativeBuildInputs.
    src = prev.fetchurl {
      url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/mprime-31.04b02.source.zip";
      hash = "sha256-9raQlbY7CRybXQA/GBUK4Pat6mlzUV8+o9m7ErP/Tr0=";
    };
    nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.unzip ];
    # The zip has files at its root (no single top dir); build from the root.
    sourceRoot = ".";
  });

  # Bash LSP probes shellcheck when available. Keep the server, but do not pull
  # the Haskell linter and its GHC build dependencies into the system closure.
  bash-language-server = prev.bash-language-server.override {
    shellcheck = prev.emptyDirectory;
  };

  # rom 0.6.1 propagates EAGAIN when the caller supplies nonblocking stderr.
  # Wait for writability instead of clearing status flags shared with the caller.
  rom = prev.rom.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./rom-nonblocking-stderr.patch ];
  });

  # Herdr: tab appearance knobs (per-state colours and font style, title

  # neg sub-attributes are merged once in packages/overlay.nix — no
  # `(prev.neg or {})` accumulation here (prev is the unmodified base).
  neg = rec {
    # albumdetails, duf, termeverything and zsh-native-syntax are not defined
    # here: neg-pkgs (applied after this overlay) provides them under the same
    # names, so the local recipes were dead. Deleting them left every drvPath
    # unchanged.
    # OmniRoute is exposed only as a flake package for `nix run` / `nix profile`;
    # its Next.js runtime deliberately stays out of every NixOS system-path.
    omniroute = callPkg (pkg "omniroute") { };
    hwctl = callPkg (inputs.rust-pkgs + "/hwctl/package.nix") { }; # Hardware control CLI — CPU boost, V-Cache masks, Nuvoton fan control
    hypr-focus = callPkg (inputs.rust-pkgs + "/hypr-focus/package.nix") { }; # Rust-based window focus CLI — set window class on focused Hyprland window
    # The stale python-era copy in neg-serg/nixos-pkgs has no `vid-info`, so
    # this one keeps the explicit path into the rust-pkgs input.
    pretty_printer = callPkg (inputs.rust-pkgs + "/pretty-printer/package.nix") { }; # coloured ppinfo + vid-info
    rsmetrx = inputs.rsmetrx.packages.${prev.stdenv.hostPlatform.system}.default;
    # Extracted to github:neg-serg/tint, which owns the build and its tests.
    # Its name is in neither `rustNegNames` nor `rustTopNames` (packages/overlay.nix):
    # the upstream recipe is consumed as built, with no `rustSlim` override here.
    tint = inputs.tint.packages.${prev.stdenv.hostPlatform.system}.default; # Colouriser for CLI output — scanners + per-tool rulesets
    nixbuild-status = callPkg (inputs.rust-pkgs + "/nixbuild-status/package.nix") { }; # One-line NixOS build status for status bars (waybar/i3bar/polybar)
    lusty = callPkg (inputs.lusty.outPath) { }; # Native file/buffer picker for Neovim — external repo ~/src/main/@projects/lusty
    # Extracted to github:neg-serg/tgchat-rs, which owns the build and its tests.
    tgchat-rs = inputs.tgchat-rs.packages.${prev.stdenv.hostPlatform.system}.default; # Telegram chat access on a grammers user session (replaces the retired Telethon tgchat)
    # Extracted to github:neg-serg/music-index-tools, which owns the crate, its
    # packaging and the self-check; the host only consumes the package.
    music-index-tools = inputs.music-index-tools.packages.${prev.stdenv.hostPlatform.system}.default; # Build/query the MERT similarity index (music-index, music-similar; embeddings via music-embed)
    # Extracted to github:neg-serg/music-ai-libs, which owns the payloads and
    # their stdlib suite; the launchers render `@MUSIC_AI_LIB@` from this.
    music-ai-libs = callPkg (inputs.music-ai-libs + "/package.nix") { }; # Music-AI payloads (embeddings, CLAP tagging, MTG heads, captioning)
    # Extracted to github:neg-serg/mpd-voice, which owns the crate, its packaging
    # and the flake checks; the host only consumes the package.
    mpd-voice = inputs.mpd-voice.packages.${prev.stdenv.hostPlatform.system}.default; # Voice control for MPD: microphone -> local STT -> player commands
    # Extracted to github:neg-serg/genlc, which owns the crate and its packaging.
    genlc = inputs.genlc.packages.${prev.stdenv.hostPlatform.system}.default; # Genelec SAM monitor control over the GLM USB adapter
    # Extracted to github:neg-serg/hypr-win-list, which owns the crate, its
    # packaging and the picker fixture check. Its wrapper prepends the binaries
    # the picker shells out to, so it must carry the host's patched vicinae and
    # its hyprland: the input's own nixpkgs copies would add a second launcher
    # and compositor to the closure.
    hypr-win-list = inputs.hypr-win-list.packages.${prev.stdenv.hostPlatform.system}.default.override {
      inherit (final) hyprland vicinae;
    }; # Hyprland window picker for vicinae dmenu
    # Extracted to github:neg-serg/telegram-notify, which owns the build and its tests.
    telegram-notify = inputs.telegram-notify.packages.${prev.stdenv.hostPlatform.system}.default; # Rust Telegram notification binaries (calendar, pill, bot, alert scanner/bridge, zfs watch)
    # Extracted to github:neg-serg/sing-box-proxy, which owns the build. The host
    # keeps the user unit, the secrets and the feature flag.
    sing-box-proxy = inputs.sing-box-proxy.packages.${prev.stdenv.hostPlatform.system}.default; # sing-box SOCKS proxy controller (on/off/status/refresh/gen/run)
    # Extracted to github:neg-serg/shtoy, which owns the crate, its packaging
    # and the CLI check. The host keeps only the local-bin symlink; shaders are
    # imported from shadertoy.com into ~/.cache/shtoy at use time.
    shtoy = inputs.shtoy.packages.${prev.stdenv.hostPlatform.system}.default; # Run Shadertoy shaders fullscreen in esshader
  };
}
