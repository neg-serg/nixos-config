{
  lib,
  mkBool,
  mkOpt,
  ...
}:
{
  options.features.system = {
    logTtys = {
      enable = mkBool "Per-TTY log classification (journalctl viewers on tty8,tty10-tty11,tty13-tty17)" true;
      crit.enable = mkBool "CRIT log viewer on tty8 (emerg..crit)" true;
      err.enable = mkBool "ERR log viewer on tty10 (errors)" true;
      warn.enable = mkBool "WARN log viewer on tty11 (warnings)" true;
      kernel.enable = mkBool "KERNEL log viewer on tty17 (kernel messages)" true;
      auth.enable = mkBool "AUTH log viewer on tty13 (auth messages)" true;
      systemd.enable = mkBool "SYSTEMD log viewer on tty14 (systemd messages)" true;
      network.enable = mkBool "NETWORK log viewer on tty15 (network daemons)" true;
      full.enable = mkBool "FULL log viewer on tty16 (all messages)" true;
      networkUnits = mkOpt (lib.types.listOf lib.types.str) [
        "NetworkManager.service"
        "sshd.service"
        "nftables.service"
      ] "Systemd units to monitor on tty15 (network TTY). Override per-host.";
    };

    # Userspace console on the login VTs: kmscon takes over the autovt VTs
    # (tty2-tty6) from the in-kernel console. tty1 stays with greetd and the log
    # TTYs stay kernel consoles — see modules/system/console/kmscon.nix for the reasons.
    kmscon.enable = mkBool "kmscon userspace console instead of agetty on the autovt VTs" true;

    # nix-ld: run prebuilt (non-Nix) glibc binaries — GitHub release tarballs,
    # AppImage payloads, vendored toolchains — instead of patchelf'ing each one.
    nixLd.enable = mkBool "run foreign dynamically linked binaries via nix-ld" true;

    # sanoid snapshot policy for the datasets holding unrecoverable data.
    zfsSnapshots.enable = mkBool "periodic sanoid snapshots for the user-data ZFS datasets" true;

    # Self-contained recovery environment on the ESP (a UKI, modules/system/
    # boot/recovery.nix): bootable from the systemd-boot menu or the firmware
    # boot menu, so a broken system no longer needs a Live USB.
    recovery = {
      enable = mkBool "recovery UKI on the ESP, bootable from systemd-boot or the firmware menu" true;

      pool = mkOpt lib.types.str "tank" "ZFS pool the recovery-enter helper imports under /mnt.";
    };

    # Daily cap on the number of system generations (each one pins its whole
    # closure in the store until nix.gc runs).
    generationPrune.enable = mkBool "prune system generations beyond the newest 25" true;

    # Auto-rollout of committed /etc/nixos changes. The watcher (user timer in
    # modules/user/nix-maid/sys/user-services/rollout-watch.nix) builds the host
    # toplevel and triggers the root-owned nixos-agent-rollout unit itself, so the
    # human stops being the last step of every rollout. Off by default: enabling
    # it means anything that can write the checkout can get root through it.
    rolloutWatch = {
      enable = mkBool "auto-deploy committed repo changes through nixos-agent-rollout" false;

      repo = mkOpt lib.types.str "/etc/nixos" ''
        Live git checkout the watcher deploys from. Not `repoRoot` from
        specialArgs: during a flake evaluation that is the store copy of the
        source, and the watcher must read the real checkout and its .git.
        Fixed to /etc/nixos: the root agent-switch consumer and Justfile still
        hardcode it, and an assertion enforces this value (ARCH-002).
      '';

      branch =
        mkOpt lib.types.str "main"
          "Branch whose tip the watcher deploys; another branch or a detached HEAD is left alone.";

      interval = mkOpt lib.types.str "*-*-* *:0/2:00" "OnCalendar expression for the watcher timer.";

      riskyPaths = mkOpt (lib.types.listOf lib.types.str) [ ] ''
        Repo literal path prefixes whose change makes the watcher stop and ask for
        a manual switch instead of deploying: a wrong secret, VPN or security-module
        change can lock the host out, and the watcher is itself part of the
        deployment mechanism. `.tack/` belongs here too: the pin lock is the only
        gate on every external source the system closure is built from, and nothing
        verifies those upstream commits cryptographically.

        The module seeds the shared set below as a plain definition rather than as
        this option's default, because a host that extends the list with
        `lib.mkAfter` would otherwise replace the default and silently lose the
        shared entries.
      '';

      ntfyUrl =
        mkOpt (lib.types.nullOr lib.types.str) null
          "ntfy topic URL for rollout reports (e.g. http://127.0.0.1:2586/system); null disables ntfy.";

      desktopNotify = mkBool "post rollout reports as desktop notifications" true;

      telegramSender =
        mkOpt (lib.types.nullOr lib.types.package) null
          "telegram-send wrapper for rollout reports (config.trantor.telegram.sender); null disables Telegram.";
    };

    # Weekly bump of the flake inputs that point at neg's own repositories. The
    # user timer (modules/user/nix-maid/sys/user-services/flake-bump.nix) runs
    # tooling/scripts/flake-bump-own.sh, which commits .tack without pushing;
    # rollout-watch reports that commit and stops because the lock is manual-only.
    # Activation needs `just switch-sudo`. Off by default: the timer turns "weekly"
    # into local commits with no human in the loop, so enabling it is a trust
    # decision, not a preference.
    flakeBump = {
      enable = mkBool "bump neg's own tack pins weekly and commit the lock" false;

      repo = mkOpt lib.types.str "/etc/nixos" ''
        Live git checkout the bump operates on. Not `repoRoot` from specialArgs:
        during a flake evaluation that is the store copy of the source, and the
        script commits into the checkout that has the .git directory.
        Fixed to /etc/nixos alongside rolloutWatch.repo (ARCH-002).
      '';

      calendar =
        mkOpt lib.types.str "Sun *-*-* 04:00:00"
          "OnCalendar expression for the weekly bump timer.";

      heavy = mkBool "also bump nix-optimized (patched/PGO Nix, hours-long rebuild)" false;
    };
  };

  # Shared risky paths, as a definition rather than the option's default: a host
  # extends the list with `lib.mkAfter`, and a list definition wins over an
  # option default instead of merging into it (a plain `lib.evalModules` run
  # shows default plus mkAfter yielding only the mkAfter entry, which would
  # silently drop every entry below).
  #
  # `.tack/` is the remote-to-root gate: the weekly bump rewrites
  # pins.lock.json and every pin that points at a GitHub repository enters the
  # system closure through it. No signature check exists for those commits, so
  # an upstream account compromise would otherwise become a root switch within
  # minutes of the bump. With the pins here, a human has to run the switch.
  config.features.system.rolloutWatch.riskyPaths = [
    "secrets/"
    ".sops.yaml"
    "modules/system/net/vpn/"
    "modules/system/net/firewall.nix"
    "modules/system/net/ssh.nix"
    "modules/system/net/proxy.nix"
    "modules/system/net/zapret2/"
    "files/net/firewall-extra.sh"
    "modules/servers/openssh/"
    "modules/security/"
    "modules/system/users.nix"
    "modules/system/boot/"
    "modules/features/system.nix"
    "modules/features/security.nix"
    "modules/user/nix-maid/sys/secrets.nix"
    "modules/user/nix-maid/sys/user-services/rollout-watch.nix"
    "modules/user/nix-maid/sys/user-services/flake-bump.nix"
    # The artifact gate: the CLI and the modules that compute its eval cache
    # keys. A change to either can make the gate accept what it used to refuse,
    # which is the point of verifying an artifact before the switch.
    "tooling/scripts/nixos-eval-gate.sh"
    "tooling/scripts/eval-gate/"
    "tooling/scripts/flake-bump-own.sh"
    "Justfile"
    ".tack/"
    # The gate definitions themselves: the watcher runs `just check-fast` from
    # the commit it deploys, so weakening a check or hook would otherwise ride
    # the same automatic switch.
    "flake/checks/"
    "flake/parts/30-checks.nix"
    "tooling/checks/"
    "tooling/scripts/lint.sh"
    ".githooks/"
  ];
}
