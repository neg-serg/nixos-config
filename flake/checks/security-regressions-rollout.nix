{
  pkgs,
  lib,
  self,
  mkScriptCheck,
  ...
}:
# Only meaningful while the mechanism exists: features.security.agentSwitch
# builds nixos-agent-switch, features.system.rolloutWatch builds the watcher.
# With either flag off the gate asserts the mechanism is really absent instead
# of failing on a missing unit.
#
# This gate used to be 150 lines of fixture: a throwaway git repository, stubbed
# systemctl/nix/readlink and the real watcher, proving a missing baseline is
# reported instead of switched. That harness only ever ran with the flags on,
# and the flags were off on trantor until 2026-12-24, so it was deleted on
# 2026-12-06 rather than kept as dead code;
# `git log -- flake/checks/security-regressions-rollout.nix` holds it. Restore
# it together with that coverage. What stays here is the part
# that is still true and still cheap: the two invariants of the root-side
# verification, which hold whenever the binary exists at all.

let
  trantor = self.nixosConfigurations.trantor.config;
  enabled =
    trantor.features.security.agentSwitch.enable && trantor.features.system.rolloutWatch.enable;
  watcher = trantor.systemd.user.services.nixos-rollout-watch.serviceConfig.ExecStart;
  agentSwitch = lib.getExe (
    lib.findFirst (p: p.name == "nixos-agent-switch")
      (throw "security-regressions-rollout: nixos-agent-switch is not in systemPackages")
      trantor.environment.systemPackages
  );
in
if enabled then
  mkScriptCheck "security-regressions-rollout" [ pkgs.gnugrep ] ''
    fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

    test -x ${watcher} || fail "the watcher is not executable"
    test -x ${agentSwitch} || fail "nixos-agent-switch is not executable"
    # The root side must verify from a real evaluation: a cache hit is
    # user-writable state, and the whole point is not to trust it as root.
    grep -q -- '--no-cache --drv --json' ${agentSwitch} \
      || fail "root verification may answer from the user-writable eval-gate cache"
    # The lock must live outside the user-owned work directory.
    grep -q '/run/nixos-agent-rollout.lock' ${agentSwitch} \
      || fail "root-owned agent lock path is missing"
    echo "check: rollout root-side invariants OK"
  ''
else
  assert !(builtins.any (p: p.name == "nixos-agent-switch") trantor.environment.systemPackages);
  pkgs.runCommand "check-security-regressions-rollout" { } ''
    echo "check: agent-triggered rollout is disabled (agentSwitch/rolloutWatch off)"
    touch $out
  ''
