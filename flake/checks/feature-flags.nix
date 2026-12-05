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
# ── feature flag guard ─────────────────────────────────────────────
# `lib.neg.enabled "<path>"` reads features.<path>.enable; a path no module
# declares silently reads false, so the gate dies quietly instead of failing
# (regression: security.lockKernelModules was declared without `.enable`).
# The option tree comes from the real host config, the paths from a text scan
# of modules/ + hosts/ (lib/feature-flags-tests.nix).

let
  # Options of the full feature tree (not of one host: trantor's domain set
  # excludes some domains, e.g. `apps`, whose flags are still legitimate).
  featuresOptions =
    (lib.evalModules {
      specialArgs = mkStubArgs (_: true);
      modules = [
        { _module.check = false; }
        # core provides the module args the feature modules take (mkBool);
        # features declares the option tree itself.
        ../../modules/core/default.nix
        ../../modules/features
      ];
    }).options.features;
in
mkOkCheck "feature-flags" (
  import ../../lib/feature-flags-tests.nix {
    inherit lib featuresOptions;
  }
)
