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
# ── Text gates from `just lint`, promoted into the flake ────────────
# Same scripts the lint recipe runs; wired here so `nix flake check`
# (the CI entry point) covers them too instead of relying on just.
# Each cd into the root they are given and only need grep (the palette
# gate also runs the dircolors file through the real parsers).

mkScriptCheck "package-annotations" [ pkgs.gnugrep ] ''
  mkdir -p "$TMPDIR/repo"
  cp -r ${../../modules} "$TMPDIR/repo/modules"
  bash ${../../scripts/dev}/check-package-annotations.sh "$TMPDIR/repo"
''
