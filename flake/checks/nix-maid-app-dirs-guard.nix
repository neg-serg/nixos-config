{
  pkgs,
  mkScriptCheck,
  ...
}:
# ── nix-maid app directory guard ───────────────────────────────────
# modules/user/nix-maid/apps/default.nix imports sibling directories via
# neg.importDir { includeDirs = true; }, which skips any directory without a
# default.nix. That makes data and plugin-bundle directories safe by default
# (no deny-list). The guard pins the contract: the importDir call, and the
# default.nix existence check inside lib/neg-helpers.nix that backs the skip.
# A hand-rolled builtins.readDir filter would import every entry and break
# evaluation with "Path '.../apps/<name>/default.nix' does not exist".

mkScriptCheck "nix-maid-app-dirs" [ pkgs.python3 ] ''
  # The gate reads its two inputs from their usual repo locations, so the build
  # gives it a scratch checkout holding only those.
  mkdir -p "$TMPDIR/repo/modules/user/nix-maid" "$TMPDIR/repo/lib"
  cp -r ${../../modules/user/nix-maid/apps} "$TMPDIR/repo/modules/user/nix-maid/apps"
  cp ${../../lib/neg-helpers.nix} "$TMPDIR/repo/lib/neg-helpers.nix"
  PYTHONPATH=${../../tooling/checks} PYTHONDONTWRITEBYTECODE=1 \
    python3 -m devchecks nix-maid-app-dirs --root "$TMPDIR/repo"
''
