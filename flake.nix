{
  description = "Neg-Serg configuration";
  # `pipe-operators` is not optional here: lib/neg-helpers.nix,
  # modules/nix/default.nix and hosts/trantor/networking.nix use `|>`. The
  # activated system also sets it in nix.settings.experimental-features; this
  # entry covers evaluation before that config exists (fresh checkout,
  # `nix flake check` on another machine). accept-flake-config is off
  # system-wide, so nix asks once per command before applying it; answering no
  # still evaluates on this host, since the system already has the feature.
  nixConfig = {
    extra-experimental-features = "pipe-operators";
  };
  inputs = {
    import-tree.url = "github:vic/import-tree";
    flake-parts.url = "github:hercules-ci/flake-parts/ea2630b7470978622c7689a1ff75d2b389175399";
    determinate = {
      url = "github:DeterminateSystems/determinate/5f516660eb6faa93f5cb83ef493345967ca719ef";
      inputs.nix.follows = "nix-src";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-src = {
      url = "github:DeterminateSystems/nix-src/74d688aa7b83ee1894ac1881eb3421b4c3fe3677";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-23-11.follows = "nixpkgs";
      inputs.nixpkgs-regression.follows = "nixpkgs";
    };
    nixpkgs.url = "github:NixOS/nixpkgs/113c61690ba6e41a3ad5d24e97c0e34f87667543";
    # AWS Emulator — the official local AWS API emulator, packaged separately.
    aws-emulator = {
      url = "github:olafkfreund/nix-aws-emulator";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    raise = { url = "github:neg-serg/raise"; inputs.nixpkgs.follows = "nixpkgs"; };
    # tint — colouriser for CLI output, extracted to its own project
    tint = { url = "github:neg-serg/tint"; inputs.nixpkgs.follows = "nixpkgs"; };
    # tgchat-rs — Telegram chat access over a grammers user session, extracted
    tgchat-rs = { url = "github:neg-serg/tgchat-rs"; inputs.nixpkgs.follows = "nixpkgs"; };
    telegram-notify = { url = "github:neg-serg/telegram-notify"; inputs.nixpkgs.follows = "nixpkgs"; };
    sing-box-proxy = { url = "github:neg-serg/sing-box-proxy"; inputs.nixpkgs.follows = "nixpkgs"; };

    # music-ai-libs — the Python payloads behind the music-AI launchers
    # (embeddings, CLAP tagging, MTG heads, audio-flamingo-next, MOSS). The
    # launchers, the venv paths, the model directories and the rendered
    # `_music_ai_env.sh` stay here; the repository owns `lib/` and its stdlib
    # suite, and the host only points `@MUSIC_AI_LIB@` at the package.
    music-ai-libs = {
      url = "github:neg-serg/music-ai-libs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # music-stack — the music-AI environments on /zero: their pins, smoke
    # tests and the operations scripts (ROCm torch swap, model mirrors, venv
    # repair, the incremental index/tags/playlists refresh). The host reads
    # `scripts/music-refresh.sh` from here for the weekly timer; the rest is
    # manual. Published (`github:neg-serg/music-stack`), so `just bump-own`
    # covers it; the live checkout stays at `~/src/nix/music-stack`.
    music-stack = {
      url = "github:neg-serg/music-stack";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixos-music — the SuperCollider live-coding and audio-creation stack:
    # the fake SC source root, the mkScQuark/mkScPlugin builders, fourteen UGen
    # plugins, nineteen sclang quarks, Dirt-Samples, VST hosting (VSTPlugin,
    # Protoplug) and the three standalone tools (midi-transcribe, virtual-midi).
    # The flake owns the derivations and the `pkgs.music.*` namespace, including
    # the renoise-redux recipe; the host keeps everything machine-specific —
    # PipeWire/JACK routing, the RME HDSPe and CamillaDSP graphs, the music-AI
    # venvs, and the licensed Renoise installers passed as `renoise-src`. The
    # repository is published (`github:neg-serg/nixos-music`), so `just bump-own`
    # covers it; the live checkout stays at `~/src/nix/nixos-music`.
    nixos-music = {
      url = "github:neg-serg/nixos-music";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # rust-pkgs — the Rust crates that used to live in packages/: the
    # local-bin-* $PATH helpers, hwctl, game, questyle-ctl, wineapps
    # and the rest. The formerly standalone hypr-win-list, mpd-voice, shtoy and
    # music-index-tools crates live there too, including their behavioral checks.
    # The repository owns their manifests, lockfiles, the shared
    # meta builder and the slimming wrapper; this flake calls
    # `final.callPackage (inputs.rust-pkgs + "/<crate>/package.nix") { }` so the
    # binaries keep building against this flake's package set (hyprland, wine,
    # sqlite) and the pkgs.neg.* attribute names stay unchanged.
    rust-pkgs = {
      url = "github:neg-serg/rust-pkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # genlc — Genelec SAM monitor control over the GLM USB adapter, extracted
    # to github:neg-serg/genlc, which owns the crate, its packaging and the CLI
    # check; this flake only consumes the package. The host keeps the adapter's
    # udev rule and the `genlc daemon` user unit.
    genlc = {
      url = "github:neg-serg/genlc";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # dsh-plugins — the DeepSeek Harness plugins that used to live in
    # modules/user/nix-maid/apps/. The flake owns the manifests, the lib trees
    # and the functional suites; the host keeps the roster, the loader rows and
    # the profile caretaker. Published as github:neg-serg/dsh-plugins; the live
    # checkout (~/src/nix/dsh-plugins) is the place to edit, and a commit there
    # reaches the build after a push and a re-lock.
    dsh-plugins = {
      url = "github:neg-serg/dsh-plugins";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # dsh-app — the DeepSeek Harness packaging and the terminal-profile data
    # that used to live here (`packages/dsh`, `tui/roster.nix`,
    # `tui/presets.nix`, the caretaker and the neg theme). The recipe is called
    # through `final.callPackage`, so `pkgs.neg.dsh` keeps its name and builds
    # against this flake's package set; the host keeps the units, the activation
    # and the two third-party plugin forks. `rust-pkgs` follows this pin for the
    # repository's own `nix build`, not for the host.
    dsh-app = {
      url = "github:neg-serg/dsh-app";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-pkgs.follows = "rust-pkgs";
    };

    # nightjob — the unattended GPU job runner (VRAM preflight, transient
    # systemd unit with a deadline, ROCm sampler, morning report). Its wrapper
    # PATH and its stdlib test suite moved with it; the host keeps the
    # `features.dev.ai.rocm` flag and installs `pkgs.neg.nightjob`.
    nightjob = {
      url = "github:neg-serg/nightjob";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # webstep — the local GUI agent loop (plan, act, verify) that drives one
    # window through computer-use-linux. The loop, its safety gates and the CLI
    # moved with it; the host keeps the models it calls (`modules/llm/gui.nix`)
    # and installs `pkgs.neg.webstep`.
    webstep = {
      url = "github:neg-serg/webstep";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nix-optimized — the evaluation-speedup work for the Nix this host runs:
    # the patched upstream build and the PGO build of Determinate Nix. The
    # packages were developed in packages/ and moved to their own repository so
    # the patch stacks and their measurements live with the code; this flake
    # keeps the top-level `pkgs.nix-eval-patched` / `pkgs.nix-det-pgo` names and
    # builds them against its own package set (overlays/dev.nix). `nix-src`
    # follows the host's input: the PGO build must use the same Determinate tree
    # the system ships.
    nix-optimized = {
      url = "github:neg-serg/nix-optimized";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nix-src.follows = "nix-src";
    };

    # llm-proxy — the context guard and tool-protocol normalizer in front of
    # llama-swap, extracted to github:neg-serg/llm-proxy (live checkout
    # ~/src/nix/llm-proxy). It owns the script, its stdlib test suite and the
    # package; the host keeps the service, the generated config and the unit.
    llm-proxy = {
      url = "github:neg-serg/llm-proxy";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # rag-search — local vector search over the notes. The repository owns the
    # CLI, its offline stdlib suite and the Python wrapper; the host keeps the
    # reranker service, model paths, Telegram units and environment wiring.
    rag-search = {
      url = "github:neg-serg/rag-search";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # kitty-font-zoom — the area-based Kitty watcher and its focused Hyprland
    # CLI. The watcher is live-linked from the checkout; the CLI is packaged.
    kitty-font-zoom = {
      url = "github:neg-serg/kitty-font-zoom";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # lazytail — the terminal log viewer, forked for configurable key bindings,
    # streaming pipes and global renderer presets. The fork owns the recipe and
    # a flake; this flake calls its package.nix against this package set and
    # keeps the top-level `lazytail` name and the rustSlim wrap.
    lazytail = {
      url = "github:neg-serg/lazytail";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # wl — the Vulkan wallpaper daemon. Its recipe (`package.nix`) and the
    # Vicinae extension that drives it (`vicinae/`) live in
    # github:neg-serg/wl; the host builds both against this package set and
    # keeps the `pkgs.wl` / `pkgs.wl-switcher` names.
    wl = {
      url = "github:neg-serg/wl";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The Vicinae extensions that have no subject repository of their own:
    # hyprwhspr dictation control and the wallhaven browser. The repository owns
    # the sources and a recipe per extension; the host builds both against this
    # package set and keeps the `pkgs.hyprwhspr` / `pkgs.wallhaven` names.
    vicinae-extensions = {
      url = "github:neg-serg/vicinae-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lusty = {
      url = "github:neg-serg/lusty";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    neg-pkgs = {
      url = "github:neg-serg/nixos-pkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.wl.follows = "wl";
      inputs.rsmetrx.follows = "rsmetrx";
      inputs.rust-pkgs.follows = "rust-pkgs";
      # waylandar's recipe reads `inputs.waylandar` as its source; following
      # here keeps one source pin and the same derivation the host built before.
      inputs.waylandar.follows = "waylandar";
    };
    # aurora — the player, its headphone-catalogue CLI and its plugins
    aurora = {
      url = "git+ssh://git@github.com/neg-serg/aurora";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    aurora-plugins = {
      url = "github:neg-serg/aurora-plugins";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Vendored Renoise/Redux installers (licensed builds, >100 MB). They cannot
    # live in this repo — GitHub rejects files >100 MB — and moving them inside
    # the tree does not help: the flake source contains tracked files only,
    # while absolute paths are forbidden in pure evaluation. Keep them under
    # $XDG_DATA_HOME (/home/neg/.local/share/nixos-src/renoise on trantor);
    # they arrive as a `path:` input — the one local input that cannot be a git
    # ref: it is a data directory with two tarballs, not a checkout.
    renoise-src = {
      url = "path:/home/neg/.local/share/nixos-src/renoise";
      flake = false;
    };
    nix-maid.url = "git+https://codeberg.org/viperML/nix-maid";
    hyprscratch = {
      url = "github:neg-serg/hyprscratch";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pleamar-config = {
      url = "git+file:///home/neg/src/nix/pleamar-config";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # aura-diary — the user unit that serves the Aura diary over loopback. The
    # module used to live in modules/user/emotion-diary.nix; the repository owns
    # the fixed origin (127.0.0.1:8080 is the localStorage scope), the miniserve
    # invocation and the two serving modes. The host sets `site` from the
    # `emotion-diary` input below, so the page is the built artifact, while the
    # checkout's write-in queue stays live in the served runtime tree.
    aura-diary = {
      url = "github:neg-serg/aura-diary";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # emotion-diary — the Aura diary application itself: the Elm sources, the
    # offline build (`nix build .#site`) and its test suite. The repository is
    # private (it carries recovered personal entries); the host consumes the
    # local checkout through a git+file input, so a root build needs no ssh key,
    # and the lock names the revision whose built site is live. The module above
    # serves that artifact and keeps the checkout's write-in queue
    # (`build/pending.js`) writable. `just bump-own` leaves it alone on purpose:
    # moving the served page is a decision, not a dependency bump.
    emotion-diary = {
      url = "git+file:///home/neg/src/@main/@projects/emotion-diary";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rsmetrx = {
      url = "github:neg-serg/rsmetrx";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    steam-config-nix = {
      url = "github:unazikx/steam-config-nix/feat/winetricks";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Pin any top-level nixpkgs attribute (pkgs.*) to an exact version from a
    # single flake input (no juggling multiple nixpkgs pins). Enabled via
    # modules/system/multiverse.nix; add pins there.
    # Pinned rev (main, 2026-09-01): unpinned resolution is blocked on this host
    # (api.github.com unreachable); update via nix flake lock --update-input multiverse.
    multiverse.url = "github:fzakaria/nixpkgs-multiverse/4e42650d06172b925d85b134fb924ae6d109cf60";
    # CachyOS-patched kernels (BORE/eevdf schedulers, zen4 CPU tunings) + ZFS
    # module. Deliberately NOT following nixpkgs: upstream warns that overriding
    # its nixpkgs input can mismatch patches and kernel versions.
    # Pinned rev (release branch, 2026-09-01) — same reason as multiverse above.
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/594956b9640690cf0079d03d6b3a6a8f380ceea3";
    # nix-cache-pin — rewrites a flake input to the newest revision whose
    # packages all have binary-cache hits (`nix run .#cache-pin-<pin>`, pins in
    # flake/cache-pin.nix). Fork: caniko/nix-cache-pin PR #20 (compromised-cache
    # ban) plus the redirect guard, which upstream does not ship yet. Follows the
    # top-level nixpkgs so the tool builds against the system pin.
    nix-cache-pin = {
      url = "github:neg-serg/nix-cache-pin";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.harbor-rs.inputs.nixpkgs.follows = "nixpkgs";
    };
    waylandar = {
      url = "github:samjoshuadud/waylandar/b46d5c348f846ca489071f2d271312ea35c019b4";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    neovim-nightly = {
      url = "github:nix-community/neovim-nightly-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];
      imports = [ (inputs.import-tree ./flake/parts) ];
    };
}
