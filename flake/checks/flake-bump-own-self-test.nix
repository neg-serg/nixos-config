{
  pkgs,
  mkScriptCheck,
  ...
}:
# The own-input bump regression uses temporary git repositories and fake
# nix/eval executables: it is offline and never touches the checked-out lock.

mkScriptCheck "flake-bump-own-self-test"
  [
    pkgs.git
    pkgs.gnused
    pkgs.jq
  ]
  ''
    bash ${../../tooling/scripts}/tests/flake-bump-own.test.sh
  ''
