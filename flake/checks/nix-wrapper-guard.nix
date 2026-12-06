{
  pkgs,
  mkScriptCheck,
  ...
}:
# ── nix wrapper guard ──────────────────────────────────────────────
# modules/user/nix-maid/cli/local-bin/bin/nix is the ~/.local/bin shim that keeps `nix …` usable
# inside the DSH workspace-write sandbox, where $HOME is read-only and nix
# cannot open its fetcher locks under ~/.cache/nix. The guard pins the
# conditionality (a writable cache root stays untouched), the argument
# passthrough, the warning when no scratch cache is usable, and the 127 on a
# missing real binary — a shim that silently swallows nix would be worse than
# the original error.

mkScriptCheck "nix-wrapper" [ pkgs.python3 ] ''
  # The gate reads the shim from its usual repo location, so the build gives it
  # a scratch checkout holding only that file.
  mkdir -p "$TMPDIR/repo/modules/user/nix-maid/cli/local-bin/bin"
  cp ${../../modules/user/nix-maid/cli/local-bin/bin/nix} \
    "$TMPDIR/repo/modules/user/nix-maid/cli/local-bin/bin/nix"
  PYTHONPATH=${../../tooling/checks} PYTHONDONTWRITEBYTECODE=1 \
    python3 -m devchecks nix-wrapper --root "$TMPDIR/repo"
''
