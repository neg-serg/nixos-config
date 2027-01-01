{ inputs, paths, ... }:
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

  # cliphist ships helper scripts for every picker it knows, each pinning its
  # picker into the runtime closure. Only `cliphist store` is used here, so drop
  # the wofi helper and keep wofi out of the system closure.
  cliphist = prev.cliphist.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      rm "$out/bin/cliphist-wofi-img"
    '';
  });

  # lazytail: terminal log viewer (ratatui) with live filtering, follow mode and
  # an MCP server. The fork owns the recipe (github:neg-serg/lazytail); it is
  # built against this package set and still rustSlim-wrapped here.
  lazytail = rustSlim (final.callPackage (inputs.lazytail + "/package.nix") { });

  # Comparing a `github:` pin's revision asks api.github.com, where an anonymous
  # caller gets 60 requests an hour: a full `tack update` overruns that, tack
  # drops to a commit lookup plus a git DAG compare and says so on stderr. The
  # token lives in the gh keyring (nix.conf carries no access-tokens here and
  # TACK_NIX_CONF_TOKENS stays unset), so the wrapper exports it when the caller
  # has none. No gh, a locked keyring or the timeout leaves the variable unset and
  # tack takes the old anonymous path. Wrapping the binary rather than its callers
  # covers `just update`, the weekly bump unit and a bare `tack` alike.
  tack = prev.writeShellApplication {
    name = "tack";
    runtimeInputs = [
      prev.tack # the pin manager itself
      prev.gh # `gh auth token`: the token from the keyring
      prev.coreutils # timeout, so a locked keyring cannot stall the weekly bump
    ];
    # Absolute path: the wrapper's own bin dir would otherwise win the lookup.
    text = ''
      if [ -z "''${GITHUB_TOKEN:-}''${GH_TOKEN:-}" ]; then
        token=$(timeout 10 gh auth token 2> /dev/null) || token=
        if [ -n "$token" ]; then
          export GITHUB_TOKEN="$token"
        fi
      fi
      exec ${prev.lib.getExe prev.tack} "$@"
    '';
  };

  # Proton builds with the shared WOW64/COPYPREFIX/SteamDeck defaults and the
  # prefix-size patch from files/patches (symlink DLLs/EXEs instead of copying
  # them into every prefix). The Steam launcher materialises them on demand
  # into compatibilitytools.d, so neither tree enters the system closure.
  proton-ge-bin-patched = prev.proton-ge-bin.overrideAttrs (
    _final: _prev: {
      userSettings = {
        PROTON_USE_WOW64 = "1";
        COPYPREFIX = "1";
        SteamDeck = "1";
      };
      steamDisplayName = "Proton-GE";
      pname = "proton-ge-bin-patched";
      postFixup = ''
        patch -d "$steamcompattool" -p1 < ${paths.path "files/patches/proton-decrease-prefix-size.patch"}
      '';
      passthru.skipUpdate = true;
      allowSubstitutes = false;
      preferLocalBuild = true;
    }
  );

  proton-cachy-bin-patched = prev.proton-cachyos-bin.overrideAttrs (
    _final: _prev: {
      userSettings = {
        PROTON_USE_WOW64 = "1";
        COPYPREFIX = "1";
        SteamDeck = "1";
      };
      steamDisplayName = "Proton-Cachy";
      pname = "proton-cachy-bin-patched";
      postFixup = ''
        patch -d "$steamcompattool" -p1 < ${paths.path "files/patches/proton-decrease-prefix-size.patch"}
      '';
      passthru.skipUpdate = true;
      allowSubstitutes = false;
      preferLocalBuild = true;
    }
  );

  # neg sub-attributes are merged once in overlays/default.nix — no
  # `(prev.neg or {})` accumulation here (prev is the unmodified base).
  neg = {
    # albumdetails, duf, termeverything and zsh-native-syntax are not defined
    # here: neg-pkgs (applied after this overlay) provides them under the same
    # names, so the local recipes were dead. Deleting them left every drvPath
    # unchanged.
    # OmniRoute is exposed only as a flake package for `nix run` / `nix profile`;
    # its Next.js runtime deliberately stays out of every NixOS system-path. The
    # recipe is neg-pkgs' now (`neg.omniroute`); do not add it back here.
    # The `rust-pkgs` crates are not listed here either: `overlays/default.nix`
    # merges `final.rustPkgs` into `neg`, so `pkgs.neg.<crate>` already resolves.
    rsmetrx = inputs.rsmetrx.packages.${prev.stdenv.hostPlatform.system}.default;
    # Extracted to github:neg-serg/tint, which owns the build and its tests.
    # Its recipe is not a `rust-pkgs` crate, so `overlays/default.nix` has no
    # `final.rustPkgs.tint` to slim: it is consumed as built, with no wrapper.
    tint = inputs.tint.packages.${prev.stdenv.hostPlatform.system}.default; # Colouriser for CLI output — scanners + per-tool rulesets
    zsnap = inputs.zsnap.packages.${prev.stdenv.hostPlatform.system}.default; # ZFS snapshot browser, finder/restorer and space stats/deletion TUI
    lusty = callPkg (inputs.lusty.outPath) { }; # Native file/buffer picker for Neovim — external repo ~/src/main/@projects/lusty
    # Extracted to github:neg-serg/tgchat-rs, which owns the build and its tests.
    tgchat-rs = inputs.tgchat-rs.packages.${prev.stdenv.hostPlatform.system}.default; # Telegram chat access on a grammers user session (replaces the retired Telethon tgchat)
    # The payloads and their stdlib suite live in github:neg-serg/music-stack
    # (`libs/`); the launchers render `@MUSIC_AI_LIB@` from this.
    music-ai = callPkg (inputs.music-stack + "/libs/package.nix") { }; # Music-AI payloads (embeddings, CLAP tagging, MTG heads, captioning)
    # Extracted to github:neg-serg/genlc, which owns the crate and its packaging.
    genlc = inputs.genlc.packages.${prev.stdenv.hostPlatform.system}.default; # Genelec SAM monitor control over the GLM USB adapter
    # Mic92's GC/optimise replacement; callPackage builds its recipe against this package set.
    fast-nix-gc = final.callPackage (inputs.fast-nix-gc + "/nix/package.nix") { }; # faster nix-collect-garbage and nix-store --optimise
    # Extracted to github:neg-serg/telegram-notify, which owns the build and its tests.
    telegram-notify = inputs.telegram-notify.packages.${prev.stdenv.hostPlatform.system}.default; # Rust Telegram notification binaries (calendar, pill, bot, alert scanner/bridge, zfs watch)
    # Extracted to github:neg-serg/sing-box-proxy, which owns the build. The host
    # keeps the user unit, the secrets and the feature flag.
    sing-box-proxy = inputs.sing-box-proxy.packages.${prev.stdenv.hostPlatform.system}.default; # sing-box SOCKS proxy controller (on/off/status/refresh/gen/run)
  };
}
