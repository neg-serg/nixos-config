{
  pkgs,
  mkScriptCheck,
  ...
}:
# Fake Nix proves all standard tier-B output modes share one eval, while
# corruption and tree changes invalidate the canonical answer safely.
mkScriptCheck "eval-gate-self-test" [ pkgs.git pkgs.jq ] ''
  bash ${../../tooling/scripts}/tests/nixos-eval-gate.test.sh
''
