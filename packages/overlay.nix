#
# Custom packages and vendored sources
# (moved out of the docs tree; keep it in sync with the code it describes)
#
#
# - This directory now holds the host overlays and the `local-bin/` launchers; package recipes
#   live in their owning repositories and are called through the flake inputs.
# - The overlay is applied in `flake/lib.nix` (`mkPkgs`); flake outputs for the custom packages are
#   exposed via `packages/flake/custom-packages.nix` (e.g. `nix build .#omp`).
# - Vendored sources live in `files/sources/` and are referenced as relative path literals (see the
#   header of `packages/overlays/vendored-sources.nix`). Files above GitHub's 100 MB limit cannot be
#   committed, so the licensed Renoise/Redux installers sit outside the repository under
#   `$XDG_DATA_HOME/nixos-src/renoise` (`/home/neg/.local/share/nixos-src/renoise` on trantor) and
#   arrive as the `renoise-src` path input (`flake.nix`, `flake = false`), consumed as
#   `inputs.renoise-src + "/<tarball>"`. Two consequences: a clone without that directory fails to
#   evaluate `renoise`/`renoise-redux`, and relocating such a file inside the tree does not help —
#   the flake source contains tracked files only, and absolute paths are rejected in pure
#   evaluation.

inputs: final: finalPrev:
let
  # Repo-root resolver (lib/neg-helpers.nix `rooted`): a package or overlay in
  # this tree reaches a tracked patch as `paths.path "files/patches/x.patch"`
  # instead of counting `./../../` levels. Handed to every overlay that needs it
  # through importOvP below, and to package files by neg.functions.callPkg.
  # The resolver itself needs the root, so this is the one place in packages/
  # that spells it out.
  # allow-relative: the bootstrap line.
  paths = (import ../lib/neg-helpers.nix).rooted ../.;

  importOv = path: import path inputs final finalPrev;
  importOvP = path: import path { inherit inputs paths; } final finalPrev;
  functions = importOvP ./overlays/functions.nix;
  tools = importOvP ./overlays/tools.nix;
  media = importOv ./overlays/media.nix;
  gui = importOv ./overlays/gui.nix;
  dev = importOv ./overlays/dev.nix;
  fixTinycc = importOv ./overlays/fix-tinycc.nix;
  trim = importOv ./overlays/trim.nix;
  vendored = importOvP ./overlays/vendored-sources.nix;

  # Rust slimming: `inputs.rust-pkgs.lib.slim` — the extracted crates' own
  # repository owns the two measured levers (lib/rust-slim.nix) and exports the
  # wrapper, so this tree keeps the size behaviour without a second copy.
  # The name lists are the single place that knows which packages are Rust —
  # `neg` names live under pkgs.neg, `top` names are the top-level attributes
  # the chunk overlays define; a package the chunk overlays no longer define
  # (elio, lazytail) wraps itself where it is defined.
  rustSlim = inputs.rust-pkgs.lib.slim;
  # Uniform crates keep their recipe in the identically named upstream directory.
  callRustPkg = name: final.callPackage (inputs.rust-pkgs + "/${name}/package.nix") { };
  rustNegNames = [
    "aurora"
    "aurora-headphones"
    "aurora-plugins"
    "blizzard"
    "dnsglobe"
    "dsh-patch"
    "game"
    "hwctl"
    "hypr-focus"
    "hypr-rearrange"
    "local-bin-audio"
    "local-bin-desktop"
    "local-bin-misc"
    "local-bin-scripts"
    "local-bin-system"
    "local-bin-tools"
    "local-bin-zsh"
    "local-bin-zsh-extra"
    "minibbs"
    "music-apply-tags"
    "nixbuild-status"
    "questyle-ctl"
    "renoise-osc"
    "scratchpad-geometry"
    "sing-box-proxy"
    "swayimg-actions"
    "telegram-notify"
    "tgchat-rs"
    "topowall"
    "vivaldi-prefs"
    "wineapps"
    "zalgo"
  ];
  rustTopNames = [
    "craft-anything"
    "figcraft"
    "pw-audioshare"
    "pwroute"
    "solidcraft"
    "sonda"
    "wl"
  ];
  chunks =
    functions // tools // media // dev // gui // fixTinycc // trim // vendored // disableChecks;
  slimChunks =
    chunks
    // builtins.listToAttrs (
      map (n: {
        name = n;
        value = rustSlim chunks.${n};
      }) rustTopNames
    );

  # WARNING: disableChecks MUST be last in the merge chain (//) below.
  # It calls overrideAttrs which resets any prior overrides on the same package.
  disableChecks = import ./overlays/disable-checks.nix inputs final finalPrev;
in
# Standard overlay pattern: merge top-level attributes
slimChunks
// {

  # vcv-rack's Makefile declares no dependency between the plugin sub-make
  # and libRack.so, but nixpkgs passes "all plugins" to one parallel make —
  # the plugin link can read libRack.so mid-write and fail with
  # "file format not recognized" (flaky). Build `all` first, then plugins in
  # postBuild (the same split nixpkgs already uses for the Darwin dist target).
  vcv-rack = finalPrev.vcv-rack.overrideAttrs (old: {
    makeFlags = builtins.filter (flag: flag != "plugins") (old.makeFlags or [ ]);
    postBuild =
      (old.postBuild or "")
      + finalPrev.lib.optionalString (!finalPrev.stdenv.hostPlatform.isDarwin) ''
        make plugins
      '';
  });

  # Host firmware subset for trantor; replaces the full linux-firmware bundle.

  # Merge all pkgs.neg sub-attributes from individual overlays, then slim the
  # Rust ones (inputs.rust-pkgs.lib.slim).
  neg =
    let
      base =
        (functions.neg or { })
        // (tools.neg or { })
        // (media.neg or { })
        // (dev.neg or { })
        // (gui.neg or { })
        // {
          game = callRustPkg "game"; # Unified game launcher
          dsh-patch = callRustPkg "dsh-patch"; # count-asserted patcher for dsh bundles and profiles
          # The harness is the dsh-app repository's recipe
          # (github:neg-serg/dsh-app), built against this package set; the
          # patcher it runs lives in rust-pkgs and is passed in, so the
          # repository needs no second copy of it.
          dsh = final.callPackage (inputs.dsh-app + "/package.nix") { inherit (final.neg) dsh-patch; }; # DeepSeek Harness agent CLI (dsh)
          # Context budget + tool-protocol guard in front of llama-swap; owned by
          # github:neg-serg/llm-proxy, built against this package set.
          llm-proxy = final.callPackage (inputs.llm-proxy + "/package.nix") { };
          # Local vector search over the notes; its repository owns the CLI,
          # offline tests and the absolute-interpreter Python wrapper.
          rag-search = final.callPackage (inputs.rag-search + "/package.nix") { };
          # Focused Kitty font-zoom control CLI; the watcher stays a live-linked
          # checkout, while this repository owns the single-command Rust crate.
          kitty-font-zoom = final.callPackage (inputs.kitty-font-zoom + "/package.nix") { };
          # Unattended GPU jobs (VRAM preflight, systemd runner, report), owned by
          # github:neg-serg/nightjob; the wrapper PATH is the repository's, so the
          # session's hyprctl/llmctl stay behind it.
          nightjob = final.callPackage (inputs.nightjob + "/package.nix") { }; # nightjob: overnight GPU jobs with a VRAM budget and a report
          # The player and its catalogue CLI are the aurora repository's own recipe
          # (`nix/package.nix`), built against this package set — the same
          # `callPackage` line as llm-proxy above and rust-pkgs below.
          aurora = final.callPackage (inputs.aurora + "/nix/package.nix") { }; # aurora: local MPD player with a Vulkan UI
          aurora-headphones = final.callPackage (inputs.aurora + "/nix/package.nix") {
            toolsOnly = true;
          }; # aurora-headphones: the headphone model catalogue CLI, without the player's Vulkan closure
          # The eight plugins that talk to the rest of the machine, as programs the player spawns
          # (a JSON line each way, no shared library). The derivation is the plugins repository's
          # own `nix/package.nix`, so the layout of a plugin directory is decided where the
          # programs live; this line only pins the revision it builds from.
          aurora-plugins = final.callPackage (inputs.aurora-plugins + "/nix/package.nix") { }; # aurora-plugins: autodj, lyrics, mpris, musicbrainz, notify, remaining, scrobble and spectroscope as programs
          renoise-redux = final.callPackage (inputs.nixos-music + "/pkgs/renoise-redux/default.nix") {
            renoiseSrc = inputs.renoise-src;
          }; # Renoise Redux VST3 plugin (licensed build); the recipe lives in nixos-music
          questyle-ctl = callRustPkg "questyle-ctl"; # USB/ALSA/PipeWire + vendor HID channel of the Questyle QCC dongle
          # The seven pleamar workers and wallpaper-palettes live at the top level
          # of the pleamar-config flake (pkgs.pleamar-*, applied after this
          # overlay in flake/lib.nix): the crates and their recipes moved there,
          # so a callPackage here would only point at a removed directory.
          local-bin-scripts = callRustPkg "local-bin-scripts"; # Rust ports of the small local-bin helper scripts
          local-bin-desktop = callRustPkg "local-bin-desktop"; # Rust ports of the desktop/media local-bin helpers
          local-bin-audio = callRustPkg "local-bin-audio"; # Rust ports of the audio helpers (audio-diag, jam, sc-live, ...)
          local-bin-misc = callRustPkg "local-bin-misc"; # Rust ports of the last local-bin helpers (pb, any, v, pw-jack wrappers)
          local-bin-zsh = callRustPkg "local-bin-zsh"; # Rust ports of the last zsh helpers (iommu-info, music-rename, music-tui, pl, read_documents)
          local-bin-zsh-extra = callRustPkg "local-bin-zsh-extra"; # Rust ports of gh-issues-export, mpd_del_album, sx, sys-relief, vol, win-vm
          # Docling (~3.9 GiB with its layout/table models): PDF/DOCX → Markdown.
          # Deliberately outside the system closure — it lives in the `ai` devshell
          # and behind the `docling` flake app; pdf2md resolves `docling` from PATH.
          #
          # saxonche is the Schematron backend doclang wants for
          # `doclang validate` without `--xsd-only` (the `schematron-saxon` extra);
          # nixpkgs ships it, so the devshell can validate `.dclx` markup fully.
          #
          # ignoreCollisions: in the pinned nixpkgs (docling 2.118.0) the full
          # package propagates `docling-slim` and BOTH install bin/docling-tools, so
          # buildEnv refuses the environment ("two given paths contain a conflicting
          # subpath", exit 25). The copies are the same version — keep the first.
          docling-env =
            (final.python3.withPackages (ps: [
              ps.docling
              ps.saxonche
            ])).overrideAttrs
              (_: {
                ignoreCollisions = true;
              });
          local-bin-system = callRustPkg "local-bin-system"; # Rust ports of the system-level local-bin/bin helpers
          wineapps = callRustPkg "wineapps"; # declarative Wine app manager (list/install/uninstall/run)
          renoise-osc = callRustPkg "renoise-osc"; # OSC client for Renoise (remote Lua eval, device/transport control)
          scratchpad-geometry = callRustPkg "scratchpad-geometry"; # persist Hyprland scratchpad rects across show/hide
          hypr-rearrange = callRustPkg "hypr-rearrange"; # move windows to the workspaces the config routes them to
          minibbs = callRustPkg "minibbs"; # tiny BBS-style message board (SQLite + HTTP)
          zalgo = callRustPkg "zalgo"; # cursed-text generator (combining marks on stdin)
          blizzard = callRustPkg "blizzard"; # animated black-metal blizzard WebP generator (fastfetch logos)
          music-apply-tags = callRustPkg "music-apply-tags"; # write ML mood/style into audio tags (was scripts/dev/music-apply-tags.py)
          vivaldi-prefs = callRustPkg "vivaldi-prefs"; # re-assert managed Vivaldi preferences
          local-bin-tools = callRustPkg "local-bin-tools"; # small $PATH helpers (fetch-covers, gen-unbound-hosts, menu-search, ren, …)
          swayimg-actions = callRustPkg "swayimg-actions"; # rotate/move/copy/wallpaper/range actions for swayimg (Rust port of the local-bin helper)
        };
    in
    base
    // builtins.listToAttrs (
      map (n: {
        name = n;
        value = rustSlim base.${n};
      }) rustNegNames
    );

  # tmd-top: real-time per-IP network traffic monitor (TUI) — pinned textual 1.0.0
  # stack on python312, see packages/tmd-top/default.nix

  # lazytail: terminal log viewer (ratatui) with live filtering, follow mode and
  # an MCP server. The fork owns the recipe (github:neg-serg/lazytail); it is
  # built against this package set and still rustSlim-wrapped here.
  lazytail = rustSlim (final.callPackage (inputs.lazytail + "/package.nix") { });

  # elio (the three-pane terminal file manager) is packaged in
  # github:neg-serg/nixos-pkgs; its overlay defines `elio` with the same
  # rustSlim wrap, so no local recipe is kept here.

  # tewi: TUI client for Transmission/qBittorrent/Deluge daemons
  # (python app, deps from nixpkgs + local geoip2fast, see packages/tewi/default.nix)

  # Code200x Unicode font family (pkgs.ttf-code2000 … ttf-code20x3) is packaged
  # in github:neg-serg/nixos-pkgs; its overlay defines the four names.

  # `python3-lto` and `buildFHSEnv` used to be wrapped here. Both were shadowed
  # before any consumer saw them — `python3-lto` by the neg-pkgs overlay and
  # `buildFHSEnv` by the last overlay in flake/lib.nix — so they were removed;
  # those owners carry the LTO/untangle and the /sbin/ldconfig fixes now.

  # xdg-desktop-portal takes the `flatpak` package only for the Flatpak portal
  # interface XML (fed to gdbus-codegen) and for the PATH wrapGApps adds; no
  # code links libflatpak. Dropping both keeps the Flatpak manager out of the
  # system closure — nothing here runs Flatpak apps, and the portal tests
  # synthesize their own fake `flatpak` executable.
  xdg-desktop-portal = finalPrev.xdg-desktop-portal.overrideAttrs (old: {
    mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Dflatpak-interfaces=disabled" ];
    buildInputs = builtins.filter (pkg: (pkg.pname or "") != "flatpak") (old.buildInputs or [ ]);
  });

  # vapoursynth-bestsource builds its own ffmpeg with `withLcms2 = true` inside
  # the upstream expression, so every generation carried a second
  # ffmpeg-9.0.2-lib (34.5 MiB) beside the one the rest of the closure uses
  # (gpu-screen-recorder and friends take the shared build). LittleCMS is
  # ffmpeg's ICC colour-management path; a frame-accurate *source* plugin hands
  # raw frames to VapourSynth and never runs an ffmpeg colour filter, so the
  # plugin is pointed at the shared build here.
  vapoursynth-bestsource = finalPrev.vapoursynth-bestsource.overrideAttrs (old: {
    buildInputs = builtins.map (
      p: if (p.pname or "") == "ffmpeg" then final.ffmpeg else p
    ) old.buildInputs;
  });

  # Ollama: the ROCm build is nixpkgs' own `ollama-rocm` again (0.40.16 at the
  # 2026-11-21 pin, substitutable from cache.nixos.org). The local copy under
  # packages/ollama-qwen38 existed because 0.32.x lacked the qwen3.8 renderer
  # and its per-arch ROCm build was not cached; both reasons are gone.

  # untangle 1.2.1 (debugpy dep for the nvim python host env): the upstream
  # GitHub tag was re-pushed, so the archive no longer matches the hash pinned
  # in nixpkgs 26.05 (fixed-output fetch fails with a hash mismatch every
  # time). Use the current official archive republished in nixos-sources v1
  # under a fixed-output pin (version still 1.2.1; the same override is applied
  # to python3-lto in flake/lib.nix).
  python3 = finalPrev.python3.override {
    packageOverrides = _pfinal: pprev: {
      untangle = pprev.untangle.overrideAttrs (_: {
        src = finalPrev.fetchurl {
          url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/untangle-1.2.1.tar.gz";
          hash = "sha256-SLInZXPYcpmNO5ZdQVufMBu2QDt3iSDTW1b/9EBeSLU=";
        };
      });
      # distutils' own test suite fails under the nix builder with
      # "RuntimeError: can't start new thread" (concurrent-thread tests). The
      # package builds fine; disable check so builds are deterministic. Needed
      # on this python3 instance too (the audio stack's scons/ffado/pipewire
      # env uses it).
      distutils = pprev.distutils.overrideAttrs (_o: {
        doCheck = false;
        checkPhase = "echo 'distutils tests disabled (can\\'t start new thread)'";
      });
    };
  };

}
