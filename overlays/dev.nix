inputs: _final: prev: {
  # bpftrace 0.25+ works with LLVM 22; use same version as the rest of the config
  bpftrace = prev.bpftrace.override { llvmPackages = prev.llvmPackages_22; };
  # GNU Radio: disable upstream tests (flaky qa_blocks_hier_block2)
  gnuradio = prev.gnuradio.overrideAttrs (_old: {
    doCheck = false;
    checkPhase = ":";
  });

  # Both Nix builds call `prev.callPackage`, not `final`: the packages read
  # `pkgs.nixDependencies` and the modular components, and moving the fixpoint changed
  # every derivation (a 12-minute PGO rebuild). Keep the call shape.
  # nix-eval-patched: nixpkgs' Nix + upstream #16244 + the evaluation-speedup patches,
  # owned by github:neg-serg/nix-optimized. Deliberately not wired into `nix.package`:
  # it is a candidate artifact and lacks Determinate's lazy-trees.
  nix-eval-patched = prev.callPackage (inputs.nix-optimized + "/nix-eval-patched/package.nix") { };

  # Determinate Nix 3.23.3 rebuilt with PGO + the five evaluation-speedup patches from
  # github:neg-serg/nix-optimized; the candidate that keeps lazy-trees, so this is what
  # `features.nix.pgoNix.enable` puts in `nix.package` (off by default,
  # modules/nix/nix-pgo.nix).
  nix-det-pgo = prev.callPackage (inputs.nix-optimized + "/nix-det-pgo/package.nix") {
    inherit (inputs) nix-src;
  };

  # Patch pre-commit to add a space before "Skipped" message
  pre-commit = prev.pre-commit.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      find $out -name run.py -exec sed -i "s/NO_FILES = '(no files to check)'/NO_FILES = '(no files to check) '/" {} +
    '';
  });

  # untangle 1.2.1: the upstream GitHub tag was re-pushed, so the nixpkgs 26.05 pin fails
  # with a hash mismatch every time. Use the archive republished in nixos-sources v1 under a
  # fixed-output pin (the same override is applied to python3-lto in flake/lib.nix).
  python3 = prev.python3.override {
    packageOverrides = _pfinal: pprev: {
      untangle = pprev.untangle.overrideAttrs (_: {
        src = prev.fetchurl {
          url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/untangle-1.2.1.tar.gz";
          hash = "sha256-SLInZXPYcpmNO5ZdQVufMBu2QDt3iSDTW1b/9EBeSLU=";
        };
      });
      # distutils' test suite fails under the nix builder ("can't start new thread");
      # the package builds fine, so disable check for determinism. Needed on this
      # python3 instance too, since the audio stack's scons/ffado/pipewire env uses it.
      distutils = pprev.distutils.overrideAttrs (_o: {
        doCheck = false;
        checkPhase = "echo 'distutils tests disabled (can\\'t start new thread)'";
      });
    };
  };
}
