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
# ── nix-maid app directory guard ───────────────────────────────────
# modules/user/nix-maid/apps/default.nix imports sibling directories via
# neg.importDir { includeDirs = true; }, which skips any directory without a
# default.nix. That makes data and plugin-bundle directories safe by default
# (no deny-list). The guard pins the contract: the importDir call, and the
# default.nix existence check inside lib/neg-helpers.nix that backs the skip.
# A hand-rolled builtins.readDir filter would import every entry and break
# evaluation with "Path '.../apps/<name>/default.nix' does not exist".

mkScriptCheck "nix-maid-app-dirs" [ pkgs.gnugrep ] ''
  # Splice the whole scripts/dev dir so the gate finds lib.sh next to itself.
  bash ${../../scripts/dev}/check-nix-maid-app-dirs.sh \
    ${../../modules/user/nix-maid/apps} \
    ${../../lib/neg-helpers.nix}
''
