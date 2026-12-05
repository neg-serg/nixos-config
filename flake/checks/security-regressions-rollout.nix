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
# Only meaningful while the mechanism exists: features.security.agentSwitch
# builds nixos-agent-switch, features.system.rolloutWatch builds the watcher.
# With either flag off the gate asserts the mechanism is really absent instead
# of failing on a missing unit.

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
  mkScriptCheck "security-regressions-rollout"
    [
      pkgs.git
      pkgs.gnugrep
      pkgs.sd
    ]
    ''
      fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

      grep -q -- '--no-cache --drv --json' ${agentSwitch} || fail "root verification may answer from the user-writable eval-gate cache"

      mkdir -p "$TMPDIR/agent-repo/.git" "$TMPDIR/agent-work"
      printf '%s\n' intact > "$TMPDIR/victim"
      ln -s "$TMPDIR/victim" "$TMPDIR/agent-work/lock"
      NIXOS_AGENT_SWITCH_WORKER=1 \
        NIXOS_AGENT_SWITCH_REPO="$TMPDIR/agent-repo" \
        NIXOS_AGENT_SWITCH_REQUEST="$TMPDIR/no-request" \
        NIXOS_AGENT_SWITCH_WORK="$TMPDIR/agent-work" \
        NIXOS_AGENT_SWITCH_LOCK="$TMPDIR/agent-lock" \
        ${agentSwitch} > "$TMPDIR/agent.log" 2>&1 || fail "agent no-request path failed"
      [ "$(cat "$TMPDIR/victim")" = intact ] || fail "agent work/lock symlink truncated its target"
      [ -f "$TMPDIR/agent-lock" ] || fail "agent did not open its independent lock"

      stubs="$TMPDIR/stubs"
      mkdir -p "$stubs"
      printf '%s\n' '#!${pkgs.bash}/bin/bash' 'exit 0' > "$stubs/just"
      printf '%s\n' \
        '#!${pkgs.bash}/bin/bash' \
        'set -eu' \
        'while [ "$#" -gt 0 ]; do' \
        '  if [ "$1" = "--out-link" ]; then shift; out_link=$1; fi' \
        '  shift' \
        'done' \
        'mkdir -p "$FAKE_BUILT"' \
        'ln -sfn "$FAKE_BUILT" "$out_link"' > "$stubs/nix"
      printf '%s\n' \
        '#!${pkgs.bash}/bin/bash' \
        'touch "$SYSTEMCTL_MARKER"' \
        'exit 1' > "$stubs/systemctl"
      printf '%s\n' \
        '#!${pkgs.bash}/bin/bash' \
        'if [ "''${1:-}" = -f ] && [ "''${2:-}" = /run/current-system ]; then' \
        '  printf "%s\\n" "$FAKE_CURRENT"' \
        'else' \
        '  exec ${pkgs.coreutils}/bin/readlink "$@"' \
        'fi' > "$stubs/readlink"
      chmod +x "$stubs"/*

      # Keep the real runtimeInputs after the stubs, so git, flock and the
      # report renderer still run, while just/nix/systemctl cannot escape.
      sd -p -s 'export PATH="' 'export PATH="$TEST_STUB_BIN:' ${watcher} > "$TMPDIR/watcher"
      chmod +x "$TMPDIR/watcher"

      repo="$TMPDIR/repo"
      git init -q -b main "$repo"
      mkdir -p "$repo/modules/security"
      printf '%s\n' fixture > "$repo/modules/security/fixture.nix"
      git -C "$repo" add modules/security/fixture.nix
      git -C "$repo" -c user.name=Check -c user.email=check@localhost commit -q -m '[security] Add regression fixture'

      export TEST_STUB_BIN="$stubs"
      export SYSTEMCTL_MARKER="$TMPDIR/systemctl-called"
      export FAKE_CURRENT="$TMPDIR/current-system"
      export FAKE_BUILT="$TMPDIR/different-system"
      mkdir -p "$FAKE_CURRENT"

      if ! output=$(ROLLOUT_WATCH_REPO="$repo" ROLLOUT_WATCH_STATE_DIR="$TMPDIR/state-empty" \
        ROLLOUT_WATCH_NO_NOTIFY=1 "$TMPDIR/watcher" 2>&1); then
        printf '%s\n' "$output" >&2
        fail "missing-baseline watcher run failed instead of reporting blocked"
      fi
      printf '%s\n' "$output" | grep -q 'blocked: no valid deployment baseline' || fail "missing baseline was not blocked"
      [ ! -e "$SYSTEMCTL_MARKER" ] || fail "missing baseline reached systemctl"
      [ ! -e "$TMPDIR/state-empty/base" ] || fail "missing-baseline run invented a base for a different toplevel"
      [ "$(cat "$TMPDIR/state-empty/status")" = blocked ] || fail "blocked status was not recorded"

      # Same bytes are already active, so bootstrapping base is safe and avoids
      # a permanent blocked state when a manual switch would not change /run.
      if ! output=$(ROLLOUT_WATCH_REPO="$repo" ROLLOUT_WATCH_STATE_DIR="$TMPDIR/state-same" \
        ROLLOUT_WATCH_NO_NOTIFY=1 FAKE_BUILT="$FAKE_CURRENT" "$TMPDIR/watcher" 2>&1); then
        printf '%s\n' "$output" >&2
        fail "same-toplevel baseline initialization failed"
      fi
      [ "$(cat "$TMPDIR/state-same/status")" = ok ] || fail "same-toplevel status is not ok"
      [ "$(cat "$TMPDIR/state-same/base")" = "$(git -C "$repo" rev-parse HEAD)" ] || fail "same-toplevel base is not HEAD"
      [ ! -e "$SYSTEMCTL_MARKER" ] || fail "same-toplevel initialization reached systemctl"

      # A valid baseline with no risky diff must retain the normal dry-run path.
      printf '%s\n' next > "$repo/README.md"
      git -C "$repo" add README.md
      git -C "$repo" -c user.name=Check -c user.email=check@localhost commit -q -m '[docs] Advance regression fixture'
      output=$(ROLLOUT_WATCH_REPO="$repo" ROLLOUT_WATCH_STATE_DIR="$TMPDIR/state-same" \
        ROLLOUT_WATCH_NO_NOTIFY=1 ROLLOUT_WATCH_DRY_RUN=1 FAKE_BUILT="$TMPDIR/next-system" \
        "$TMPDIR/watcher" 2>&1) || fail "valid-baseline dry run failed"
      printf '%s\n' "$output" | grep -q 'dry run: would activate' || fail "valid baseline did not reach the normal plan"
      [ ! -e "$SYSTEMCTL_MARKER" ] || fail "dry run reached systemctl"

      # SEC-003: the weekly bump commits flake.lock and nothing else. No
      # signature check covers the own-repository inputs the lock pins, so
      # the lock is the remote-to-root gate: the watcher must report it and
      # leave the switch to a human. The state keeps the baseline from the
      # dry-run case above, so the diff is known.
      printf '%s\n' '{"nodes":{}}' > "$repo/flake.lock"
      git -C "$repo" add flake.lock
      git -C "$repo" -c user.name=Check -c user.email=check@localhost commit -q -m '[flake] Bump own project inputs'
      if ! output=$(ROLLOUT_WATCH_REPO="$repo" ROLLOUT_WATCH_STATE_DIR="$TMPDIR/state-same" \
        ROLLOUT_WATCH_NO_NOTIFY=1 FAKE_BUILT="$TMPDIR/lock-system" "$TMPDIR/watcher" 2>&1); then
        printf '%s\n' "$output" >&2
        fail "flake.lock-only commit failed instead of reporting blocked"
      fi
      printf '%s\n' "$output" | grep -q 'blocked: manual-only paths changed' || fail "flake.lock commit was not blocked"
      printf '%s\n' "$output" | grep -q '^flake\.lock$' || fail "flake.lock was not named in the block report"
      [ "$(cat "$TMPDIR/state-same/status")" = blocked ] || fail "flake.lock block was not recorded"
      [ ! -e "$SYSTEMCTL_MARKER" ] || fail "flake.lock commit reached systemctl"
      echo "check: rollout, notification and firewall security regressions OK"
    ''
else
  assert !(builtins.any (p: p.name == "nixos-agent-switch") trantor.environment.systemPackages);
  pkgs.runCommand "check-security-regressions-rollout" { } ''
    echo "check: agent-triggered rollout is disabled (agentSwitch/rolloutWatch off)"
    touch $out
  ''
