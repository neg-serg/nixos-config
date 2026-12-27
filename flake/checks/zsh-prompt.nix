{
  pkgs,
  mkScriptCheck,
  ...
}:
# The custom left prompt segment passes $PWD to `p10k segment -t`, which
# prompt-expands the string again. A literal % in a directory name must survive
# (%o is otherwise swallowed: "%oldwork" renders as "ldwork") and must not
# inject %F{...} colour escapes.
mkScriptCheck "zsh-prompt" [ pkgs.zsh pkgs.python3 ] ''
    mkdir -p "$TMPDIR/prompt/%oldwork" "$TMPDIR/prompt/%F{1}inject" "$TMPDIR/home/%oldwork"
    P10K_FILE=${../../files/shell/zsh/.p10k.zsh} \
    HOME="$TMPDIR/home" \
    python3 - "$TMPDIR" <<'PY'
  import os, re, subprocess, sys

  base = sys.argv[1]
  p10k = os.environ["P10K_FILE"]
  home = os.environ["HOME"]
  script = (
      "p10k() { :; }; source " + p10k + "; "
      'p10k() { args=("$@"); }; prompt_neg; '
      'print -rnP -- "''${args[5]}"'
  )
  cases = [
      (os.path.join(base, "prompt", "%oldwork"), os.path.join(base, "prompt", "%oldwork")),
      (os.path.join(base, "prompt", "%F{1}inject"), "%F{1}inject"),
      (os.path.join(home, "%oldwork"), "~/%oldwork"),
  ]
  for cwd, needle in cases:
      out = subprocess.check_output(["zsh", "-fc", script], cwd=cwd, text=True)
      visible = re.sub(r"\x1b\[[0-9;]*m", "", out)
      assert needle in visible, f"{cwd}: expected {needle!r} in {visible!r}"
      assert "%%oldwork" not in visible, visible
  print(f"check: zsh prompt renders {len(cases)} percent-path cases OK")
  PY
''
