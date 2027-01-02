#
# Host package set: overlay aggregate plus the machine-local launchers; recipes live in
# their owning repositories (overlays/AGENTS.md). Renoise/Redux installers sit outside the
# repo: `renoise-src` is a fixed-output fetch from $XDG_DATA_HOME/nixos-src/renoise in
# `overlays/vendored-sources.nix`, so a machine without those files can evaluate but not build
# `renoise`.

inputs: final: finalPrev:
let
  # Repo-root resolver (lib/neg-helpers.nix `rooted`): packages reach tracked patches as
  # `paths.path "files/patches/x.patch"` instead of counting `./../../` levels. Handed to
  # overlays via importOvP and to package files by neg.functions.callPkg.
  # The bootstrap line: the resolver itself needs the root, so this is the one place in
  # overlays/ that spells it out.
  # allow-relative: the bootstrap line.
  paths = (import ../lib/neg-helpers.nix).rooted ../.;

  importOv = path: import path inputs final finalPrev;
  importOvP = path: import path { inherit inputs paths; } final finalPrev;
  functions = importOvP ./functions.nix;
  tools = importOvP ./tools.nix;
  media = importOv ./media.nix;
  gui = importOv ./gui.nix;
  dev = importOv ./dev.nix;
  trim = importOv ./trim.nix;
  vendored = importOvP ./vendored-sources.nix;

  # Rust crates: github:neg-serg/rust-pkgs owns the crate list, the recipes and the two
  # measured slimming levers (`lib/rust-slim.nix`); its overlay runs in `flake/lib.nix`
  # first, so every crate is already `final.rustPkgs.<crate>`. This tree only slims them and
  # keeps the `pkgs.neg.*` names. The extra names below are Rust binaries whose recipes live
  # in their own flakes (aurora, sing-box, telegram, grammers), so `rust-pkgs` cannot list them.
  rustSlim = inputs.rust-pkgs.lib.slim;
  slimNames = builtins.attrNames final.rustPkgs ++ [
    "aurora"
    "aurora-headphones"
    "aurora-plugins"
    "sing-box-proxy"
    "telegram-notify"
    "tgchat-rs"
  ];
  # Top-level Rust names this tree still defines; the rest are slimmed where
  # their owner defines them (nixos-pkgs wraps its own).
  rustTopNames = [
    "pwroute"
    "wl"
  ];
  chunks = functions // tools // media // dev // gui // trim // vendored // disableChecks;
  slimChunks =
    chunks
    // builtins.listToAttrs (
      map (n: {
        name = n;
        value = rustSlim chunks.${n};
      }) rustTopNames
    );

  # disableChecks must be last in the merge chain (//) below: it calls overrideAttrs, which
  # resets any prior overrides on the same package.
  disableChecks = import ./disable-checks.nix inputs final finalPrev;
in
slimChunks
// {

  # Merge the host's own entries with the input's crate set, then slim every Rust name
  # once. Chunk overlays merge last: their recipes call `prev.callPackage` and keep the
  # derivation they had before the crates moved out.
  neg =
    let
      base = {
        # dsh recipe lives in github:neg-serg/dsh-app and receives the rust-pkgs patcher
        # here, so that repository needs no second copy of it.
        dsh = final.callPackage (inputs.dsh-app + "/package.nix") { inherit (final.neg) dsh-patch; }; # DeepSeek Harness agent CLI (dsh)
        # Context budget + tool-protocol guard in front of llama-swap
        # (github:neg-serg/llm-proxy).
        llm-proxy = final.callPackage (inputs.llm-proxy + "/package.nix") { };
        # Local vector search over the notes (github:neg-serg/rag-search).
        rag-search = final.callPackage (inputs.rag-search + "/package.nix") { };
        # Focused Kitty font-zoom CLI; the watcher stays a live-linked checkout.
        kitty-font-zoom = final.callPackage (inputs.kitty-font-zoom + "/package.nix") { };
        # Local GUI agent loop (plan, act, verify) over the llama-swap fleet, owned by
        # github:neg-serg/webstep; the wrapper PATH carries the interpreter and wl-copy.
        webstep = final.callPackage (inputs.webstep + "/package.nix") { }; # webstep: GUI agent loop driving one window
        # Player recipe is the aurora repository's own (`nix/package.nix`).
        aurora = final.callPackage (inputs.aurora + "/nix/package.nix") { }; # aurora: local MPD player with a Vulkan UI
        aurora-headphones = final.callPackage (inputs.aurora + "/nix/package.nix") {
          toolsOnly = true;
        }; # aurora-headphones: the headphone model catalogue CLI, without the player's Vulkan closure
        # Eight plugin programs the player spawns, one JSON line each way, no shared library.
        # The derivation is the plugins repository's own `nix/package.nix`, so a plugin
        # directory layout is decided where the programs live.
        # Host patch until the aurora-plugins pin contains c4aa2b4 (then drop both the
        # patch file and this overrideAttrs): publish embedded tag covers via MPD
        # readpicture when the album folder has no image file. Role: eight plugin
        # programs (autodj, lyrics, mpris, musicbrainz, notify, remaining, scrobble, spectroscope).
        aurora-plugins =
          (final.callPackage (inputs.aurora-plugins + "/nix/package.nix") { }).overrideAttrs
            (old: {
              patches = (old.patches or [ ]) ++ [ ./aurora-plugins-mpris-embedded-art.patch ];
            });
        renoise-redux = final.callPackage (inputs.nixos-music + "/pkgs/renoise-redux/default.nix") {
          renoiseSrc = final.renoise-src;
        }; # Renoise Redux VST3 plugin (licensed build); the recipe lives in nixos-music
        # The seven pleamar workers and wallpaper-palettes live at the top level of the
        # pleamar-config flake (pkgs.pleamar-*), so they are deliberately absent from `neg`.

        # Docling (~3.9 GiB with its models): PDF/DOCX → Markdown, outside the system closure —
        # it lives in the `ai` devshell and behind the `docling` flake app.
        # saxonche is the Schematron backend `doclang validate` needs without `--xsd-only`.
        # ignoreCollisions: docling 2.118.0 propagates `docling-slim` and both install
        # bin/docling-tools, so buildEnv fails with "two given paths contain a conflicting
        # subpath" (exit 25); the copies are the same version, so keep the first.
        docling-env =
          (final.python3.withPackages (ps: [
            ps.docling
            ps.saxonche
          ])).overrideAttrs
            (_: {
              ignoreCollisions = true;
            });
      }
      // final.rustPkgs
      // (functions.neg or { })
      // (tools.neg or { })
      // (media.neg or { })
      // (dev.neg or { })
      // (gui.neg or { });
    in
    builtins.mapAttrs (
      name: value: if builtins.elem name slimNames then rustSlim value else value
    ) base;

  # tmd-top, tewi, elio and the four Code200x fonts are packaged in
  # github:neg-serg/nixos-pkgs; the host only installs them (modules/monitoring,
  # modules/torrent).

  # `python3-lto` and `buildFHSEnv` used to be wrapped here but were shadowed before any
  # consumer saw them, so both owners carry their fixes now; do not re-wrap.

  # ollama-rocm is nixpkgs' own again (0.40.16 at the 2026-11-21 pin, substitutable).

}
