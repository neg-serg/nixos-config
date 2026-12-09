{ inputs, nixpkgs, ... }:
let
  # NOTE: hy3 comes from nixpkgs 26.11 (0.57.0), built by mkHyprlandPlugin
  # against the same Hyprland 0.57.2 the system ships; the nixos-pkgs plugin
  # overlay adds only the local detach patch. The github:outfoxxed/hy3 flake
  # input tracked a newer Hyprland and its .so failed to load here (undefined
  # symbol IModeAlgorithm::getFSHandler); it was never used, so the input is
  # gone (audit 2026-09-15).

  bintoolsBootstrapFix = _: prev: {
    bintools = prev.bintools // {
      passthru = (prev.bintools.passthru or { }) // {
        isFromBootstrapFiles =
          (prev.bintools.passthru.bintools.passthru.isFromMinBootstrap or false)
          || (prev.bintools.passthru.bintools.passthru.isFromBootstrapFiles or false);
      };
    };
  };

  mkPkgs =
    system:
    import nixpkgs {
      inherit system;
      overlays = [
        bintoolsBootstrapFix
        # The session starts the compositor without uwsm: `programs.hyprland`
        # defaults `withUWSM` to false on 0.57, and start-hyprland is called
        # directly. `pkgs.hyprland` would otherwise keep the default uwsm build,
        # so every helper that references it (hyprctl wrappers, user units, the
        # login plugin) pulled a second compositor build into the closure. Pin
        # the package set to the build the session runs; the module's own
        # `override { withUWSM = false; }` is idempotent on top of it.
        (_final: prev: {
          hyprland = prev.hyprland.override { withUWSM = false; };
        })
        # CachyOS kernel packages — overlays.default builds against OUR nixpkgs
        # rev (the pinned overlay would hijack the whole flake nixpkgs pin and
        # break the pinned Hyprland build); kernels are exposed as pkgs.cachyosKernels.*.
        inputs.nix-cachyos-kernel.overlays.default
        # xdg-desktop-portal-hyprland deliberately comes from nixpkgs: since
        # 1.4.1 it carries the event-loop busy-spin fix (upstream #417 "core:
        # fix loop hangup detection"). The former flake pin (rev 08d99f72 =
        # 1.4.0) silently downgraded the nixpkgs package and burned ~160% CPU.
        # The SuperCollider live-coding stack (github:neg-serg/nixos-music).
        # Applied before the local overlay so `overlays/` files and
        # host modules can address every derivation as `pkgs.music.<name>`;
        # it also owns the `supercollider` build (no QtWebEngine help browser),
        # which the UGen plugins compile against.
        inputs.nixos-music.overlays.default
        # The Rust crates: one overlay owns the crate list, each package.nix is
        # called against this package set, and `overlays/default.nix` reads
        # `final.rustPkgs.<crate>` instead of rebuilding the path by hand.
        inputs.rust-pkgs.overlays.default
        # Local overlay first (for packages not yet migrated)
        ((import ../overlays/default.nix) inputs)
        # The pleamar shell's own flake: engine + patched worker crates
        inputs.pleamar-config.overlays.default
        # External package flake (github:neg-serg/nixos-pkgs)
        inputs.neg-pkgs.overlays.default
        # Last overlay wins: neg-pkgs defines python3-lto from prev.python3
        # and drops the untangle src override, so re-apply the vendored-source
        # fix here (upstream tag was re-pushed → hash mismatch otherwise).
        (_final: prev: {
          python3-lto = prev.python3.override {
            packageOverrides = _pythonSelf: _pythonSuper: {
              enableOptimizations = true;
              enableLTO = true;
              reproducibleBuild = false;
              untangle = _pythonSuper.untangle.overrideAttrs (_: {
                src = prev.fetchurl {
                  url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/untangle-1.2.1.tar.gz";
                  hash = "sha256-SLInZXPYcpmNO5ZdQVufMBu2QDt3iSDTW1b/9EBeSLU=";
                };
              });
              distutils = _pythonSuper.distutils.overrideAttrs (_o: {
                doCheck = false;
              });
            };
          };
        })
        # onetbb's test suite is flaky under the nix builder (SIGABRT in
        # concurrency tests: test_collaborative_call_once, test_concurrent_vector,
        # test_task_arena ...). The library builds fine; only its tests crash
        # intermittently, which fails the build. Disable check so it builds
        # deterministically.
        (_final: prev: {
          onetbb = prev.onetbb.overrideAttrs (_old: {
            doCheck = false;
          });
        })
        # distutils' own test suite fails under the nix builder with
        # "RuntimeError: can't start new thread" (concurrent-thread tests).
        # scons (and others) pull python3Packages.distutils directly; force
        # doCheck=false + a no-op checkPhase at the python3Packages package-set
        # level so every consumer builds distutils without the failing tests.
        (_final: prev: {
          python3Packages = prev.python3Packages.overrideScope (
            _pythonSelf: _pythonSuper: {
              distutils = _pythonSuper.distutils.overrideAttrs (_o: {
                doCheck = false;
                checkPhase = "echo 'distutils tests disabled (can\\'t start new thread)'";
              });
            }
          );
        })
        # pipewire builds FFADO (FireWire) and ROC support by default. FFADO
        # pulls scons + a python3 env whose distutils tests fail with "can't
        # start new thread" under the nix builder. Neither FFADO nor ROC
        # streaming is needed on this host; disable both so pipewire builds
        # without the ffado/roc/scons/distutils chain.
        (_final: prev: {
          pipewire = prev.pipewire.override {
            ffadoSupport = false;
            rocSupport = false;
          };
        })
        # nixos-unstable rewrote buildFHSEnv on lib.extendMkDerivation
        # (fixed-point __functor: the argument may be a config set OR a function).
        # The neg-serg/nixos-pkgs wrapper does
        # `args: prev.buildFHSEnv (args // {...})`, which throws "expected a set
        # but found a function" when called with the new function-style argument.
        #
        # This overlay is last, so it wins. It re-calls the
        # stock nixpkgs implementation against THIS fixpoint: `prev.callPackage`
        # binds `pkgsHostTarget` (what multiPkgs/targetPkgs are called with) to
        # prev, which is final for every package except buildFHSEnv itself. The
        # /sbin/ldconfig Steam RT3 fix is kept for both argument styles.
        #
        # Before this, the stock function came from a fresh
        # `import inputs.nixpkgs { config.allowUnfree = true; }`: a second
        # evaluation of nixpkgs without the flake overlays. Every FHS package an
        # overlay changes (llvm, mesa, the fonts, the python toolchain) was built
        # twice — once for the system, once for the FHS env — and the duplicates
        # sat in the system closure beside their originals.
        (_final: prev: {
          buildFHSEnv =
            let
              stock = prev.callPackage (prev.path + "/pkgs/build-support/build-fhsenv-bubblewrap") { };
              ldconfigFix = ''
                if [ -L $out/usr/sbin/ldconfig ] && [ -f $out/usr/bin/ldconfig ]; then
                  cp -f $out/usr/bin/ldconfig $out/usr/sbin/ldconfig
                fi
              '';
              fix =
                a:
                a
                // {
                  extraBuildCommands = (a.extraBuildCommands or "") + ldconfigFix;
                };
            in
            args: stock (if builtins.isFunction args then (pkgs: fix (args pkgs)) else fix args);
        })
      ];
      config = {
        allowAliases = false;
        # Unfree is allowed wholesale, and that is the honest policy: the
        # closure needs more than a hand-written allowlist can track (the
        # proprietary VST2 SDK behind vstplugin, lsfg-vk, Geekbench AI,
        # ttf-code2000 for the editor fonts, steam), and a predicate keyed on
        # `pname` cannot match version-suffixed font derivations at all -
        # `ttf-code2000-1.176` was the package the old predicate's
        # `allowUnfreePredicate` never saw, while `allowUnfree = true` next to
        # it made the predicate dead code. Do not reintroduce one without a
        # list that survives font bumps.
        allowUnfree = true;
        doCheckByDefault = false;
      };
    };

  mkCustomPkgs = pkgs: import ./packages.nix { inherit pkgs inputs; };
in
{
  inherit mkPkgs mkCustomPkgs;
}
