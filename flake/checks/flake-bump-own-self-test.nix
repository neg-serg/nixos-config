{
  pkgs,
  mkScriptCheck,
  ...
}:
# The own-pin bump regression uses temporary git repositories and fake
# tack/nix/eval executables: it is offline and never touches the checked-out
# .tack directory.

mkScriptCheck "flake-bump-own-self-test"
  [
    pkgs.git
    pkgs.gnused
    pkgs.jq
  ]
  ''
    bash ${../../tooling/scripts}/tests/flake-bump-own.test.sh
  ''
