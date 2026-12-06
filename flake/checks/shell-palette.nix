{
  pkgs,
  mkScriptCheck,
  ...
}:
# The shell palette gate feeds the dircolors file to the real parsers as well
# as comparing the two colour tables. A line they reject — a bare `bashrc` or
# `@.service` — leaves LS_COLORS empty in every fresh shell: uutils aborts the
# whole file, GNU silently drops the line, and the guard's own awk parser
# skipped both, so nothing failed until a new terminal window came up
# colourless. Both binaries are passed in *and required*, so the gate cannot
# degrade to a no-op if an attribute moves.
mkScriptCheck "shell-palette" [ pkgs.uutils-coreutils-noprefix pkgs.python3 ] ''
  mkdir -p "$TMPDIR/repo/files/shell/dircolors"
  cp ${../../files/shell/dircolors/dircolors} "$TMPDIR/repo/files/shell/dircolors/dircolors"
  cp -r ${../../files/shell/zsh-native-syntax} "$TMPDIR/repo/files/shell/zsh-native-syntax"
  DIRCOLORS_PARSERS="${pkgs.coreutils}/bin/dircolors:${pkgs.uutils-coreutils-noprefix}/bin/dircolors" \
    DIRCOLORS_PARSERS_REQUIRED=1 \
    PYTHONPATH=${../../tooling/checks} PYTHONDONTWRITEBYTECODE=1 \
    python3 -m devchecks shell-palette --root "$TMPDIR/repo"
''
