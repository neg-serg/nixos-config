{
  lib,
  self,
  mkOkCheck,
  ...
}:
# ── rollout risky-path coverage guard ─────────────────────────────
# Every host's rolloutWatch.riskyPaths must cover the gate definitions the
# watcher trusts from the same commit (`just check-fast`). See
# lib/rollout-risky-paths-tests.nix.
let
  tests = import ../../lib/rollout-risky-paths-tests.nix { inherit lib; };
  riskyPathsByHost = lib.mapAttrs (
    _: cfg: cfg.config.features.system.rolloutWatch.riskyPaths
  ) self.nixosConfigurations;
in
mkOkCheck "rollout-risky-paths" (tests.forHosts riskyPathsByHost)
