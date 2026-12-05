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
# ── switch patch guard ─────────────────────────────────────────────
# The patched switch binary and this guard now ship from
# github:neg-serg/nixos-pkgs, the recipe's owning repository (the same move as
# rom and camilladsp). The gate stays here because this tree is where the
# patched binary is activated, and the fingerprint is shell text inside a Rust
# string: a rebase can silently restore shell interpolation, open a
# user-controlled FIFO/device as root, or retain a stale stamp across an
# unhashable/failed switch. The input's own flake runs the same script as
# `checks.<system>.switch-patch-guard`.

mkScriptCheck "switch-patch-guard" [ pkgs.gnugrep ] ''
  bash ${inputs.neg-pkgs}/packages/switch-to-configuration-ng/check-patch.sh \
    ${inputs.neg-pkgs}/packages/switch-to-configuration-ng/switch-to-configuration-ng-skip-unchanged-user-switch.patch
''
