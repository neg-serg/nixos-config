# Let the agent finish a rollout: polkit lets the main user start one root-owned
# unit, `nixos-agent-rollout.service`, which activates only the store path named
# in `.agent/switch-request`. The NOPASSWD entry for `nixos-rebuild` is gone on
# purpose (modules/security/default.nix): activating the user-writable flake as
# root IS arbitrary root, and this narrows the shape of that power, not the
# power itself. Off by default; features.security.agentSwitch.enable.

# The pieces: the build runs with the main user's uid (root's libgit2 refuses a
# user-owned repository) and only the verified store path is activated as root;
# HEAD, the dirty-file list and the artifact land in the journal
# (`journalctl -u nixos-agent-rollout`); a start without a request file is a
# no-op that exits 0, because switch-to-configuration may start the unit while
# activating an unrelated generation and a failed start fails that activation.

# Polkit boundary measured 2026-10-17: starting this unit as the main user is
# allowed; stop/restart of other units and transient `systemd-run` (which runs
# as root) are denied without authentication. An unexplained window of
# successful unauthenticated calls that afternoon never reproduced — treat it
# as an unresolved historical anomaly, not an active grant.

# The cost, spelled out: with this on, anything running as the main user can
# install a root unit by writing the flake and requesting a switch. The request
# gate keeps accidents out, not an adversary. Turn the flag off (and switch once
# with a password) to remove the mechanism again.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.features.security.agentSwitch or { };
  systemdUser = config.lib.neg.systemdUser;
  host = config.networking.hostName;
  mainUser = config.lib.neg.mainUser;
  mainGroup = config.users.users.${mainUser}.group;
  mainHome = config.users.users.${mainUser}.home;

  # Written by the agent (see .agent/workflows/rebuild.md), consumed and removed
  # on a successful switch. Gitignored: it must not count as a tree change.
  requestFile = "/etc/nixos/.agent/switch-request";

  # writeShellApplication, not writeShellScript: the unit runs this through
  # /run/current-system/sw/bin, which links a package with a bin/ directory.
  agentSwitch = pkgs.writeShellApplication {
    name = "nixos-agent-switch";
    runtimeInputs = [
      config.nix.package # nix build / nix-env --set
      pkgs.coreutils # readlink/head/tr for the request-and-artifact checks
      pkgs.git # rev-parse/status, so the journal records what was activated
      pkgs.util-linux # setpriv: run the build with the repo owner's uid
      pkgs.systemd # systemd-run: detach the activation into its own scope
      # A build that fetches a git+ssh flake input runs `nc` from the user's
      # `ProxyCommand`; without it the fetch died with "exec: nc: not found"
      # and a verified toplevel stayed unactivated (2026-11-25).
      pkgs.netcat # ssh ProxyCommand for git+ssh flake inputs (nc via ~/.ssh/config)
    ];
    text = ''
      # The service only *launches* the rollout and returns: switch-to-configuration
      # starts this unit while activating (2026-10-17) and a Type=oneshot start
      # job on a running instance deadlocks the activation against the process
      # running it. The work lives in a transient unit, outside every generation.
      if [ "''${NIXOS_AGENT_SWITCH_WORKER:-0}" != 1 ]; then
        # A worker already running (or launched by a spurious start during an
        # activation) makes this a no-op; the flock below is the second guard.
        if systemctl is-active --quiet nixos-agent-rollout-work.service; then
          echo "nixos-agent-rollout-work is already running; nothing to do"
          exit 0
        fi
        systemd-run --quiet --collect --no-block \
          --unit=nixos-agent-rollout-work \
          --setenv=NIXOS_AGENT_SWITCH_WORKER=1 \
          --setenv=PATH=/run/current-system/sw/bin \
          "$0" "$@"
        exit 0
      fi

      repo=''${NIXOS_AGENT_SWITCH_REPO:-/etc/nixos}
      request=''${NIXOS_AGENT_SWITCH_REQUEST:-${lib.escapeShellArg requestFile}}
      # Env seams so the guards can be exercised as a user. The real unit locks
      # under root-owned /run: a lock in the user-writable work directory could
      # be a symlink and make this root process truncate an arbitrary file.
      work=''${NIXOS_AGENT_SWITCH_WORK:-/run/nixos-agent-switch}
      lock=''${NIXOS_AGENT_SWITCH_LOCK:-/run/nixos-agent-rollout.lock}

      # One switch at a time: an agent rollout, a stray start and a human
      # `nh os switch` all end in switch-to-configuration, and two at once
      # scrambled the generations on 2026-10-17.
      mkdir -p "$work"
      exec 9> "$lock"
      if ! flock -n 9; then
        echo "another rollout holds $lock; nothing to do"
        exit 0
      fi

      [ -d "$repo/.git" ] || { echo "not a git flake: $repo" >&2; exit 1; }
      [ -f "$request" ] || {
        # Missing request is "nothing to do", not a failure: the unit has no
        # WantedBy, but switch-to-configuration can still start it while
        # activating a generation, and exiting 1 there turned a stray start into
        # a failed activation of an unrelated switch (2026-10-17: `nh os switch`
        # exited 4 because the previous run had consumed the file).
        echo "no switch request: $request — nothing to do"
        echo "the agent records the verified toplevel there; see .agent/workflows/rebuild.md"
        exit 0
      }

      expected="$(head -n1 "$request" | tr -d '[:space:]')"
      case "$expected" in
        /nix/store/*) ;;
        *) echo "switch request does not name a store path: $expected" >&2; exit 1 ;;
      esac

      # Run git as the repo owner, not root: in a user-owned repo `.git/config`
      # can set core.fsmonitor or clean filters that `git status` executes —
      # under root they would run before artifact verification and outside the
      # logged HEAD/dirty record. Keep safe.directory for the setpriv uid too.
      git_repo() {
        setpriv --reuid "${mainUser}" --regid "${mainGroup}" --init-groups \
          env HOME="${mainHome}" USER="${mainUser}" LOGNAME="${mainUser}" \
          git --no-optional-locks -c core.fsmonitor=false -c "safe.directory=$repo" -C "$repo" "$@"
      }

      echo "agent switch: HEAD=$(git_repo rev-parse HEAD)"
      dirty="$(git_repo status --porcelain)"
      if [ -n "$dirty" ]; then
        echo "agent switch: the tree is DIRTY; these changes are part of what gets activated:"
        echo "$dirty"
      fi

      install -d -o "${mainUser}" -g "${mainGroup}" -m 0755 "$work"
      # The flake belongs to the main user; root's libgit2 refuses a user-owned
      # repository, so build with that user's uid and activate the verified
      # artifact as root. Verify with a fresh, parallel evaluation: a different
      # toplevel is refused and root never evaluates the flake. `--no-cache` is
      # deliberate — the gate's memo under ~/.cache is user-writable, so a
      # planted entry could name any store path as `expected` (~2-4 s).
      PATH="${pkgs.jq}/bin:$PATH"
      if [ -x "$repo/tooling/scripts/nixos-eval-gate.sh" ]; then
        json=$(setpriv --reuid "${mainUser}" --regid "${mainGroup}" --init-groups \
          env HOME="${mainHome}" XDG_CACHE_HOME="${mainHome}/.cache" \
          bash "$repo/tooling/scripts/nixos-eval-gate.sh" --no-cache --drv --json)
        current=$(jq -r '.toplevel' <<<"$json")
      else
        current=$(setpriv --reuid "${mainUser}" --regid "${mainGroup}" --init-groups \
          env HOME="${mainHome}" XDG_CACHE_HOME="${mainHome}/.cache" \
          nix eval --raw "$repo#nixosConfigurations.${host}.config.system.build.toplevel.outPath")
      fi
      if [ "$current" != "$expected" ]; then
        echo "refusing to switch: the tree now builds $current, not the verified $expected" >&2
        echo "rebuild, update $request and start this unit again" >&2
        exit 1
      fi
      built="$expected"
      # Fail closed if the verified artifact was garbage-collected meanwhile.
      nix path-info "$built" > /dev/null

      # Activate exactly the verified artifact: set the system profile and run
      # the generation's switch-to-configuration (what nixos-rebuild and nh do),
      # so no flake evaluation happens as root at all.
      nix-env --profile /nix/var/nix/profiles/system --set "$built"
      NIXOS_INSTALL_BOOTLOADER=1 "$built/bin/switch-to-configuration" switch
      rm -f "$request"
      echo "agent switch: activated $built"
    '';
  };
in
lib.mkIf (cfg.enable or false) {
  # The script is installed into the system profile so the unit can exec it
  # through /run/current-system, which keeps the unit file a *constant* string.
  # switch-to-configuration stops units whose definition changed, and the old
  # version embedded store paths (ExecStart, PATH, LOCALE_ARCHIVE) that moved on
  # every nixpkgs bump: that killed an in-flight activation on 2026-10-17 and
  # left the profile and /run/current-system on different generations.
  environment.systemPackages = [ agentSwitch ];

  # The unit must be byte-identical in every generation: switch-to-configuration
  # stops units whose definition changed, which killed an activation from inside
  # the running unit on 2026-10-17. Units cannot come from environment.etc (the
  # module owns /etc/systemd/system as a store symlink), so the store-path-bearing
  # defaults (ExecStart, PATH from `path`, LOCALE_ARCHIVE, TZDIR from
  # systemd.globalEnvironment) are forced to the constant values below.
  systemd.services.nixos-agent-rollout = systemdUser.mkSystemService {
    description = "Activate the agent-prepared ${host} flake (verified toplevel only)";
    presets = [ "oneshot" ];
    # Empty: PATH comes from the stable string below, not a makeBinPath list.
    path = [ ];
    environment = {
      PATH = lib.mkForce "/run/current-system/sw/bin";
      LOCALE_ARCHIVE = lib.mkForce "/run/current-system/sw/lib/locale/locale-archive";
      TZDIR = lib.mkForce "/etc/zoneinfo";
    };
    serviceConfig = {
      ExecStart = "/run/current-system/sw/bin/nixos-agent-switch";
      # A switch builds the closure and then activates it: the 90 s oneshot
      # default would cut the build short.
      TimeoutStartSec = "infinity";
    };
  };

  # polkit lets the main user — and a sandboxed agent, which cannot exec setuid
  # sudo under `no_new_privs` — start exactly this unit without authentication.
  # One unit, one verb; the artifact check inside remains the actual gate.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        action.lookup("unit") == "nixos-agent-rollout.service" &&
        action.lookup("verb") == "start" &&
        subject.user == "${config.lib.neg.mainUser}"
      ) {
        return polkit.Result.YES;
      }
    });

  '';

}
