inputs: _final: prev: {
  # bpftrace 0.25+ works with LLVM 22; use same version as the rest of the config
  bpftrace = prev.bpftrace.override { llvmPackages = prev.llvmPackages_22; };
  # Security: avoid insecure Mbed TLS 2 by aliasing to v3
  mbedtls_2 = prev.mbedtls;
  # GNU Radio: disable upstream tests (flaky qa_blocks_hier_block2)
  gnuradio = prev.gnuradio.overrideAttrs (_old: {
    doCheck = false;
    checkPhase = ":";
  });

  # The two Nix builds call `prev.callPackage`, not `final`: the package reads
  # `pkgs.nixDependencies` and the modular nix components, and moving the
  # fixpoint changed every component derivation even though the output tree is
  # the same (a 12-minute PGO rebuild). Keep the call shape the packages had
  # when they lived in packages/.
  # Candidate Nix build: nixpkgs' Nix + upstream #16244 + the evaluation-speedup
  # patch stack. Owned by github:neg-serg/nix-optimized (live checkout
  # ~/src/nix/nix-optimized); this overlay keeps the top-level
  # `pkgs.nix-eval-patched` / `pkgs.nix-det-pgo` names and builds them against
  # this package set. Deliberately not wired into `nix.package` — it
  # is a measurement/candidate artifact, and it lacks Determinate's lazy-trees
  # (the caveat is in the package's header comment).
  nix-eval-patched = prev.callPackage (inputs.nix-optimized + "/nix-eval-patched/package.nix") { };

  # Determinate Nix 3.23.3 rebuilt with PGO + the five evaluation-speedup
  # patches their tree accepts (github:neg-serg/nix-optimized). The one
  # candidate that keeps lazy-trees, so this is what
  # `features.nix.pgoNix.enable` puts in `nix.package` (off by default;
  # modules/nix/nix-pgo.nix).
  nix-det-pgo = prev.callPackage (inputs.nix-optimized + "/nix-det-pgo/package.nix") {
    inherit (inputs) nix-src;
  };

  # Reserved for development/toolchain overlays

  # Patch pre-commit to add a space before "Skipped" message
  pre-commit = prev.pre-commit.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      find $out -name run.py -exec sed -i "s/NO_FILES = '(no files to check)'/NO_FILES = '(no files to check) '/" {} +
    '';
  });

  # untangle 1.2.1 (debugpy dep for the nvim python host env): the upstream
  # GitHub tag was re-pushed, so the archive no longer matches the hash pinned
  # in nixpkgs 26.05 (fixed-output fetch fails with a hash mismatch every
  # time). Use the current official archive republished in nixos-sources v1
  # under a fixed-output pin (version still 1.2.1; the same override is applied
  # to python3-lto in flake/lib.nix).
  python3 = prev.python3.override {
    packageOverrides = _pfinal: pprev: {
      untangle = pprev.untangle.overrideAttrs (_: {
        src = prev.fetchurl {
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
