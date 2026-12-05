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
# ── fzf opts guards ────────────────────────────────────────────────
# fzf parses FZF_*_OPTS values as its own CLI options; a standalone '#'
# token silently truncates them (regression: commit 5cd4942a dropped all
# colors/binds). fzf-opts-guard pins the predicate, fzf-opts parses the
# real trantor values with fzf itself.

mkOkCheck "fzf-opts-guard" (import ../../lib/fzf-opts-tests.nix)
