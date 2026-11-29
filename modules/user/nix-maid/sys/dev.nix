{
  pkgs,
  lib,
  config,
  neg,

  ...
}:
let
  inherit (config.users.users.neg) home;

  cfg = config.features.dev;
  enableCpp = cfg.enable && (cfg.cpp.enable or false);
  enableJoern = cfg.enable && (cfg.pkgs.joern or false);

  # ccache-aware compiler wrappers (bash scripts that exec ccache /real/gcc)
  # Scripts — NOT symlinks — so ccache can always resolve the real compiler path.
  ccacheGcc =
    pkgs.runCommand "ccache-gcc"
      {
        meta.priority = 4; # higher priority than default (5), so gcc/g++/c++ wrappers win over raw gcc
        inherit (pkgs) gcc ccache bash;
      }
      ''
          mkdir -p "$out/bin"
          for comp in gcc g++ c++; do
            realComp="$gcc/bin/$comp"
            cat > "$out/bin/$comp" << WRAPPER
        #!$bash/bin/bash -e
        exec "$ccache/bin/ccache" "$realComp" "\$@"
        WRAPPER
            chmod +x "$out/bin/$comp"
          done
      '';

in
{
  config = lib.mkIf (cfg.enable or false) (
    lib.mkMerge [
      {
        # Packages
        environment.systemPackages = [
          pkgs.direnv # Extension for your shell to load/unload env vars
          pkgs.nix-direnv # A fast, persistent use_nix implementation for direnv
          pkgs.sccache # Compiler cache for Rust and C/C++ (RUSTC_WRAPPER), shared by cargo builds
        ]
        ++ lib.optionals enableJoern [ pkgs.neg.joern ]
        ++ lib.optionals enableCpp [
          # C/C++ compiler + cache only: cmake/ninja and the clangd/lldb
          # toolchain live in the `cpp` devshell (gcc stays because `cc` builds
          # tree-sitter parsers at runtime).
          ccacheGcc # ccache-wrapper for gcc/g++/c++ (higher priority via symlinkJoin)
          pkgs.ccache # ccache CLI binary itself
          pkgs.gcc # compiler runtime libs
        ];

        # Environment Variables
        environment.variables = {
          # C/C++ compilation cache
          # /cache itself is root:nixbld (sandboxed builds); the user's own cache lives
          # in a subdirectory it owns, or ccache cannot create its lock file and
          # silently stops caching.
          CCACHE_DIR = "/cache/user";
          CCACHE_COMPRESS = "1";
          # 40G here and 40G for sccache fit the 100G tank/cache quota with room to spare.
          CCACHE_MAXSIZE = "40G";
          CMAKE_C_COMPILER_LAUNCHER = "ccache";
          CMAKE_CXX_COMPILER_LAUNCHER = "ccache";

          # Rust
          CARGO_HOME = "${home}/.local/share/cargo";
          RUSTUP_HOME = "${home}/.local/share/rustup";
          # sccache caches Rust builds of everything cargo does *not* compile
          # incrementally — the upstream README is explicit: "Incrementally compiled
          # crates cannot be cached. By default, in the debug profile Cargo will use
          # incremental compilation for workspace members and path dependencies."
          # Dependencies keep being cached with the default settings, so switching
          # incremental off globally would buy nothing and cost the fast edit loop;
          # projects that want the workspace crates cached too set
          # `[profile.dev] incremental = false` in their own Cargo.toml.
          # Every rustc call goes through the cache. The server is the user unit in
          # sys/user-services/sccache.nix, not one a client spawns: a server started
          # from a sandboxed session cannot write the cargo target dirs, so the cache
          # silently stops growing while still reporting hits from stale entries
          # (2026-11-29: 1506 compilations and 1506 write errors). The client uses the
          # default 127.0.0.1:4226, which that unit owns.
          RUSTC_WRAPPER = "sccache";
          # The local daemon exits after 600 s idle by default, so the first build
          # after a pause pays a server start; 0 keeps it resident (sccache docs).
          SCCACHE_IDLE_TIMEOUT = "0";
          SCCACHE_DIR = "/cache/sccache";
          # tank/cache is a 100G dataset shared with ccache (40G there); both caps fit.
          SCCACHE_CACHE_SIZE = "40G";

          # Haskell
          GHCUP_USE_XDG_DIRS = "1";

          # Go
          GOMODCACHE = "${home}/.cache/gomod";

          # CUDA / LLVM
          CUDA_CACHE_PATH = "${home}/.cache/cuda";
          LLVM_PROFILE_FILE = "${home}/.cache/llvm/%h-%p-%m.profraw";

          # Python
          PYLINTHOME = "${home}/.config/pylint";

          # Java
          _JAVA_OPTIONS = "-Djava.util.prefs.userRoot=${home}/.config/java";

          # Hardware / Firmware
          QMK_HOME = "${home}/src/qmk_firmware";

          # VM
          VAGRANT_HOME = "${home}/.local/share/vagrant";
        };
      }

      # GHCi reads $XDG_CONFIG_HOME/ghc/ghci.conf (GHC user's guide, "The .ghci
      # files") and never ~/.ghci, so the global tuning belongs here.
      (neg.mkHomeFiles {
        ".config/ghc/ghci.conf".text = ''
          -- GHCi tuning: run loaded modules as native code and optimise them.
          :set -fobject-code
          :set -O2
        '';
      })
    ]

  );
}
