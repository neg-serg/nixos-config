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
# Gates the root-side rollout invariants (uncached verification, root-owned
# lock, git run as the repo owner with fsmonitor off) and tests `--no-renames`
# diffs against the built watcher's real `risky_pattern`: a rename out of
# modules/security/ must match, a plain non-risky edit must not.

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
  mkScriptCheck "security-regressions-rollout" [ pkgs.gnugrep pkgs.git ] ''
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

    grep -A 5 'git_repo()' ${agentSwitch} | grep -q 'setpriv --reuid' \
      || fail "agent-switch git_repo no longer drops root via setpriv"
    grep -A 5 'git_repo()' ${agentSwitch} | grep -q 'core.fsmonitor=false' \
      || fail "agent-switch git_repo does not disable core.fsmonitor"

    # Git+ssh flake pins fetch over ssh with an `nc` ProxyCommand; the unit's
    # own PATH has neither unless watchScript pins them in runtimeInputs.
    wpath=$(grep -m1 '^export PATH=' ${watcher} | sed -e 's/^export PATH="//' -e 's/:\$PATH"$//')
    PATH="$wpath" command -v ssh > /dev/null || fail "watcher PATH cannot find ssh"
    PATH="$wpath" command -v nc > /dev/null || fail "watcher PATH cannot find nc (ProxyCommand)"

    mkdir -p "$TMPDIR/git-check"
    git -C "$TMPDIR/git-check" init -q -b main
    git -C "$TMPDIR/git-check" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
    printf '#!${pkgs.bash}/bin/bash\ntouch "%s/fsmon-ran"\n' "$TMPDIR" > "$TMPDIR/fsmon-hook"
    chmod +x "$TMPDIR/fsmon-hook"
    git -C "$TMPDIR/git-check" config core.fsmonitor "$TMPDIR/fsmon-hook"
    git -C "$TMPDIR/git-check" --no-optional-locks -c core.fsmonitor=false status --porcelain
    [ ! -e "$TMPDIR/fsmon-ran" ] || fail "git status executed a core.fsmonitor hook"

    # Risky filter uses the exact diff flag and regex from the built watcher.
    # (Full watcher script is not run here: it reads /run/current-system, which
    # does not exist in the build sandbox.)
    grep -q -- 'diff --name-only --no-renames' ${watcher} \
      || fail "watcher diff dropped --no-renames"
    risky_pattern=$(grep -m1 '^risky_pattern=' ${watcher} | cut -d"'" -f2)
    [ -n "$risky_pattern" ] || fail "could not read risky_pattern from watcher"

    dir="$TMPDIR/wrepo"
    mkdir -p "$dir/modules/security" "$dir/docs"
    git -C "$dir" init -q -b main
    git -C "$dir" config user.email t@t
    git -C "$dir" config user.name t
    echo a > "$dir/modules/security/example.nix"
    git -C "$dir" add modules/security/example.nix
    git -C "$dir" commit -qm base
    base=$(git -C "$dir" rev-parse HEAD)

    git -C "$dir" mv modules/security/example.nix modules-moved.nix
    git -C "$dir" commit -qm rename
    head_rev=$(git -C "$dir" rev-parse HEAD)
    [ -n "$(git -C "$dir" diff --name-only --no-renames "$base..$head_rev" | grep -E "$risky_pattern" || true)" ] \
      || fail "renamed risky path did not match watcher risky_pattern"
    # Control: default rename-only diff hides the source path and misses regex.
    [ -z "$(git -C "$dir" diff --name-only "$base..$head_rev" | grep -E "$risky_pattern" || true)" ] \
      || fail "default diff unexpectedly listed the source path of a rename"

    echo note > "$dir/docs/note.md"
    git -C "$dir" add docs/note.md
    git -C "$dir" commit -qm note
    head2=$(git -C "$dir" rev-parse HEAD)
    [ -z "$(git -C "$dir" diff --name-only --no-renames "$head_rev..$head2" | grep -E "$risky_pattern" || true)" ] \
      || fail "non-risky change falsely matched risky_pattern"

    echo "check: rollout root-side invariants OK"
  ''
else
  assert !(builtins.any (p: p.name == "nixos-agent-switch") trantor.environment.systemPackages);
  pkgs.runCommand "check-security-regressions-rollout" { } ''
    echo "check: agent-triggered rollout is disabled (agentSwitch/rolloutWatch off)"
    touch $out
  ''
