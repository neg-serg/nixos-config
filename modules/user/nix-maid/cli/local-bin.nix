{
  lib,
  config,
  pkgs,
  neg,
  inputs,
  ...
}:
{
  config = lib.mkIf (config.lib.neg.enabled "gui") (
    neg.mkHomeFiles (
      let
        # Path to the script sources
        binDir = ./local-bin/bin;
        # Data files of the local-bin tools (the window-class table of
        # menu-search, see raise_window_for there) — these are configuration,
        # not scripts, so they live under files/ and are rendered verbatim.
        filesDir = config.lib.neg.path "files/menu-search";

        # The music-AI launchers are a package in github:neg-serg/music-stack
        # (`libs/`): the repository owns the scripts and their interpreter/venv
        # preamble, while the values below stay host options. The package
        # renders the scripts at build time; here they are only linked into
        # ~/.local/bin.
        musicLaunchers = pkgs.callPackage (inputs.music-stack + "/libs/launchers.nix") {
          musicAiLibs = pkgs.neg.music-ai;
          python = pkgs.python312;
          midiTranscribePayload = pkgs.music.midi-transcribe-payload;
          gccLibDir = "${pkgs.gcc.cc.lib}/lib"; # libstdc++/libgomp for the torch wheels
          zlibLibDir = "${pkgs.zlib}/lib"; # libz
          zstdLibDir = "${pkgs.zstd.out}/lib"; # libzstd (torch >= 2.13 links it)
          musicAiBase = "/zero/ai/music-ai";
          hfHome = config.features.media.audio.musicTagging.hfHome;
          mtgVenv = config.features.media.audio.musicTagging.mtgVenv;
          mtgModels = config.features.media.audio.musicTagging.mtgModels;
          describeModel = config.features.media.audio.musicTagging.describeModel;
          describeDevice = config.features.media.audio.musicTagging.describeDevice;
          describeEngine = config.features.media.audio.musicTagging.describeEngine;
          describeGpuModel = config.features.media.audio.musicTagging.describeGpuModel;
        };

        # The user-facing names the package installs. `_music_ai_env.sh` stays
        # in the package: each launcher sources it by its rendered store path,
        # so it needs no entry of its own in ~/.local/bin.
        musicNames = [
          "audio-analysis"
          "audio-beats"
          "demucs"
          "groovae"
          "midi-transcribe-gpu"
          "moss-music"
          "music-describe"
          "music-embed"
          "music-mtg-tags"
          "music-tags"
          "pitch-f0"
          "rave"
          "rave-vc"
          "seed-vc"
          "stems"
          "triposr"
          "tts-clone"
          "whisperx"
        ];
        musicEntries = neg.mkDirEntries ".local/bin" musicNames (name: {
          source = "${musicLaunchers}/bin/${name}";
        });

        # 1. Scripts still kept in this tree (the nix wrapper, the neru menu).
        # We filter for regular files.
        binFiles =
          if builtins.pathExists binDir then
            builtins.readDir binDir |> lib.filterAttrs (_: v: v == "regular")
          else
            { };

        # Every script under bin/ becomes ~/.local/bin/<name> unless the
        # special-case table below provides the name itself (the `//` merge
        # discards those auto entries; their values are never forced).
        autoEntries = neg.mkDirEntries ".local/bin" (builtins.attrNames binFiles) (name: {
          executable = true;
          text = builtins.readFile (binDir + "/${name}");
        });

        # 2. Special cases (Substitutions)

      in
      autoEntries
      // musicEntries
      // {
        # The standalone package pins its Python interpreter; no source copy or
        # PYTHONPATH substitution is needed in this module.
        ".local/bin/rag-search".source = lib.getExe pkgs.neg.rag-search;
        # Rust port (rust-pkgs/local-bin-tools): no interpreter, no PYTHONPATH.
        ".local/bin/ren".source = lib.getExe' pkgs.neg.local-bin-tools "ren";
        # Rust port (rust-pkgs/pretty-printer): no interpreter, no PYTHONPATH.
        ".local/bin/vid-info".source = lib.getExe' pkgs.neg.pretty-printer "vid-info";
        # Rust ports of two former scripts (rust-pkgs/local-bin-tools).
        ".local/bin/menu-search".source = lib.getExe' pkgs.neg.local-bin-tools "menu-search";
        ".local/bin/paths".source = lib.getExe' pkgs.neg.local-bin-tools "paths";
        ".local/bin/window-activate".source = lib.getExe' pkgs.neg.local-bin-tools "window-activate";
        ".local/bin/surfingkeys-server".source = lib.getExe' pkgs.neg.local-bin-tools "surfingkeys-server";
        ".local/bin/fetch-covers".source = lib.getExe' pkgs.neg.local-bin-tools "fetch-covers";
        # Rust ports of the remaining scripts/ helpers (rust-pkgs/local-bin-scripts).
        ".local/bin/pass-2col".source = lib.getExe' pkgs.neg.local-bin-scripts "pass-2col";
        ".local/bin/punzip".source = lib.getExe' pkgs.neg.local-bin-scripts "punzip";
        ".local/bin/tty-log".source = lib.getExe' pkgs.neg.local-bin-scripts "tty-log";
        ".local/bin/journal-clean.sh".source = lib.getExe' pkgs.neg.local-bin-scripts "journal-clean";
        ".local/bin/music-highlevel".source = lib.getExe' pkgs.neg.local-bin-scripts "music-highlevel";
        # Rust ports of the system-level helpers (rust-pkgs/local-bin-system).
        ".local/bin/steam-cloud-fix".source = lib.getExe' pkgs.neg.local-bin-system "steam-cloud-fix";
        ".local/bin/dsh-statusline".source = lib.getExe' pkgs.neg.local-bin-system "dsh-statusline";
        ".local/bin/sw".source = lib.getExe' pkgs.neg.local-bin-system "sw";
        ".local/bin/shade".source = lib.getExe' pkgs.neg.local-bin-system "shade";
        ".local/bin/main-menu".source = lib.getExe' pkgs.neg.local-bin-system "main-menu";
        ".local/bin/surfingkeys-extension-patch".source =
          lib.getExe' pkgs.neg.local-bin-system "surfingkeys-extension-patch";
        ".local/bin/dsh-url".source = lib.getExe' pkgs.neg.local-bin-system "dsh-url";
        ".local/bin/qr".source = lib.getExe' pkgs.neg.local-bin-system "qr";
        ".local/bin/pdf2md".source = lib.getExe' pkgs.neg.local-bin-system "pdf2md";
        ".local/bin/upstream-radar".source = lib.getExe' pkgs.neg.local-bin-system "upstream-radar";
        # The helper shells out to curl and 7zz (rust-pkgs/local-bin-system/src/
        # vsmlrt_models.rs). Neither is in the system package set on purpose, so
        # pin both here instead of relying on PATH.
        ".local/bin/vsmlrt-models".source = pkgs.writeShellScript "vsmlrt-models" ''
          export PATH=${
            lib.makeBinPath [
              pkgs.curl # downloads the model archive
              pkgs._7zz # 7-Zip, extracts the archive
            ]
          }:$PATH
          exec ${lib.getExe' pkgs.neg.local-bin-system "vsmlrt-models"} "$@"
        '';
        ".local/bin/nix-updates".source = lib.getExe' pkgs.neg.local-bin-system "nix-updates";
        # Rust ports of the audio helpers (rust-pkgs/local-bin-audio).
        ".local/bin/audio-diag".source = lib.getExe' pkgs.neg.local-bin-audio "audio-diag";
        ".local/bin/jam".source = lib.getExe' pkgs.neg.local-bin-audio "jam";
        ".local/bin/shabda".source = lib.getExe' pkgs.neg.local-bin-audio "shabda";
        ".local/bin/synth".source = lib.getExe' pkgs.neg.local-bin-audio "synth";
        ".local/bin/midi-bridge".source = lib.getExe' pkgs.neg.local-bin-audio "midi-bridge";
        ".local/bin/renoise-osc-config".source = lib.getExe' pkgs.neg.local-bin-audio "renoise-osc-config";
        ".local/bin/sc-live".source = lib.getExe' pkgs.neg.local-bin-audio "sc-live";
        ".local/bin/sc-record".source = lib.getExe' pkgs.neg.local-bin-audio "sc-record";
        ".local/bin/flacspec".source = lib.getExe' pkgs.neg.local-bin-audio "flacspec";
        ".local/bin/mp".source = lib.getExe' pkgs.neg.local-bin-audio "mp";
        ".local/bin/nb".source = lib.getExe' pkgs.neg.local-bin-audio "nb";
        ".local/bin/qe".source = lib.getExe' pkgs.neg.local-bin-audio "qe";
        # Rust ports of the last local-bin helpers (rust-pkgs/local-bin-misc).
        ".local/bin/pb".source = lib.getExe' pkgs.neg.local-bin-misc "pb";
        ".local/bin/any".source = lib.getExe' pkgs.neg.local-bin-misc "any";
        ".local/bin/v".source = lib.getExe' pkgs.neg.local-bin-misc "v";
        ".local/bin/sclang-pwj".source = lib.getExe' pkgs.neg.local-bin-misc "sclang-pwj";
        ".local/bin/renoise-pwj".source = lib.getExe' pkgs.neg.local-bin-misc "renoise-pwj";
        # Rust ports of the last zsh helpers (rust-pkgs/local-bin-zsh).
        ".local/bin/iommu-info".source = lib.getExe' pkgs.neg.local-bin-zsh "iommu-info";
        ".local/bin/music-rename".source = lib.getExe' pkgs.neg.local-bin-zsh "music-rename";
        ".local/bin/read_documents".source = lib.getExe' pkgs.neg.local-bin-zsh "read_documents";
        ".local/bin/pl".source = lib.getExe' pkgs.neg.local-bin-zsh "pl";
        ".local/bin/music-tui".source = lib.getExe' pkgs.neg.local-bin-zsh "music-tui";
        # Rust ports of the remaining zsh helpers (rust-pkgs/local-bin-zsh-extra).
        ".local/bin/gh-issues-export".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "gh-issues-export";
        ".local/bin/mpd_del_album".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "mpd_del_album";
        ".local/bin/sx".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "sx";
        ".local/bin/sys-relief".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "sys-relief";
        ".local/bin/vol".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "vol";
        ".local/bin/win-vm".source = lib.getExe' pkgs.neg.local-bin-zsh-extra "win-vm";

        # Rust ports of the desktop/media helpers (rust-pkgs/local-bin-desktop).
        ".local/bin/pic-notify".source = lib.getExe' pkgs.neg.local-bin-desktop "pic-notify";
        ".local/bin/screenrec".source = lib.getExe' pkgs.neg.local-bin-desktop "screenrec";
        ".local/bin/clip".source = lib.getExe' pkgs.neg.local-bin-desktop "clip";
        ".local/bin/screenshot-toast".source = lib.getExe' pkgs.neg.local-bin-desktop "screenshot-toast";
        ".local/bin/pic-info".source = lib.getExe' pkgs.neg.local-bin-desktop "pic-info";
        ".local/bin/pic-ocr".source = lib.getExe' pkgs.neg.local-bin-desktop "pic-ocr";
        # pic-dirs-list stays out of user PATH: the pic-dirs service invokes
        # the packaged command directly. cursor-stretch and
        # hypr-resize-proportional had no consumers and were removed upstream.
        ".local/bin/wl-restore".source = lib.getExe' pkgs.neg.local-bin-desktop "wl-restore";
        ".local/bin/unlock".source = lib.getExe' pkgs.neg.local-bin-desktop "unlock";
        ".local/bin/kitty-font-zoom".source = lib.getExe pkgs.neg.kitty-font-zoom;
        ".local/bin/pngoptim".source = lib.getExe' pkgs.neg.local-bin-desktop "pngoptim";
        # The Ferris Sweep flasher from github:neg-serg/wellum (pinned input):
        # the package carries the QMK toolchain and the keymap from the store.
        # `just wellum*` runs the live checkout instead, so an uncommitted
        # keymap edit flashes only through that recipe.
        ".local/bin/wellum".source = "${
          inputs.wellum.packages.${pkgs.stdenv.hostPlatform.system}.default
        }/bin/wellum";

        # Rust port of the former shell helper (rust-pkgs/local-bin-tools).
        ".local/bin/dsh-worktree".source = lib.getExe' pkgs.neg.local-bin-tools "dsh-worktree";
        # Rust port of the former shell helper (rust-pkgs/shtoy).
        ".local/bin/shtoy".source = lib.getExe' pkgs.neg.shtoy "shtoy";
        # Rust port of the former shell helper (github:neg-serg/sing-box-proxy).
        # `proxy gen` writes the VM inbounds as unauthenticated 0.0.0.0:10811/10812;
        # rebind them to loopback so only the authenticated 10810 stays on the LAN.
        ".local/bin/proxy".source = pkgs.writeShellScript "proxy" ''
          set -e
          umask 077
          ${lib.getExe' pkgs.neg.sing-box-proxy "proxy"} "$@"
          case "''${1:-}" in
            gen | refresh)
              cfg="''${XDG_CONFIG_HOME:-$HOME/.config}/sing-box-trojan/config.json"
              [ -f "$cfg" ] || exit 0
              tmp="$cfg.tmp.$$"
              ${lib.getExe pkgs.jq} '
                (.inbounds[] | select(.tag == "in-lan-vm" or .tag == "in-lan-vm-http") | .listen) = "127.0.0.1"
              ' "$cfg" > "$tmp"
              mv "$tmp" "$cfg"
              ;;
          esac
        '';
        # Rust port of the former shell helper (rust-pkgs/swayimg-actions).
        # The .sh name is kept: files/gui/swayimg/init.lua execs that path.
        ".local/bin/swayimg-actions.sh".source = lib.getExe' pkgs.neg.swayimg-actions "swayimg-actions";
        ".local/bin/gen-unbound-hosts".source = lib.getExe' pkgs.neg.local-bin-tools "gen-unbound-hosts";
        ".local/bin/hypr-focus-hist" = {
          executable = true;
          source = "${pkgs.neg.hypr-focus}/bin/hypr-focus";
        };
        # menu-search reads it to match a tray entry to its window (the id in the
        # tray registry vs. the window class); deleting the file only costs the
        # fallback to the heuristic match, it is not an error.
        ".config/menu-search/window-class.tsv" = {
          text = builtins.readFile (filesDir + "/window-class.tsv");
        };
      }
    )
  );
}
