{
  pkgs,
  lib,
  nixpkgs,
  inputs,
  self,
  mkOkCheck,
  mkScriptCheck,
  mkStubArgs,
  textCheckSource,
}:
# ── Relative-path guard ────────────────────────────────────────────
# modules/, hosts/ and overlays/ reach repo files through config.lib.neg.*,
# neg.rooted or the injected `paths` resolver — never by
# counting `../..` segments, which break when the file *or* the caller moves
# and say nothing about what they point at. The guard runs the same script
# `just lint` runs, on a copy of the three trees, and accepts a deliberate
# exception only via a `# allow-relative: <reason>` /
# `# allow-relative-file: <reason>` marker.

# `nix flake check` evaluates the flake outputs but not every package's
# derivation graph; force each drvPath so a broken callPackage in overlays/
# fails the check set instead of waiting for the first build.

let
  system = pkgs.stdenv.hostPlatform.system;
  packages = self.packages.${system};
in
builtins.deepSeq (builtins.mapAttrs (_: p: p.drvPath) packages) (
  pkgs.runCommand "check-packages-eval" { } ''
    echo "check: ${toString (builtins.length (builtins.attrNames packages))} flake packages evaluate"
    touch $out
  ''
)
