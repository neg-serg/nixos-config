##
# Module: user/nix-maid/sys/user-services/flake-bump — run
# tooling/scripts/flake-bump-own.sh weekly: it bumps the tack pins of neg's own
# repositories, keeps only the bumps whose toplevel eval passes (aurora's
# package must also build) and commits .tack locally, never pushes.
##

# rollout-watch reports that commit and stops: activation still needs
# `just switch-sudo`.

# Why the user manager: the bump needs neg's git identity and network access,
# and `tack update` / `nix eval` run as the user. Hand-rolled like
# rollout-watch's: lib/systemd-user.nix's mkOneshotTimer emits system units, so
# the commit would run as root.

# Quirks: it runs the LIVE checkout (features.system.flakeBump.repo), not the
# store copy, because the script commits into that checkout and reads its .git;
# --allow-skip keeps a tick quiet when the tree is dirty or another branch is
# checked out, while a failed eval or a broken aurora build still exits non-zero.
# Restart = "no" and Persistent = false: a missed Sunday 04:00 is skipped instead
# of bursting at boot, and a failing input waits for the next weekly tick.

# Options: features.system.flakeBump.{enable,repo,calendar,heavy}
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.features.system.flakeBump;

  args = lib.optionalString cfg.heavy " --all" + " --allow-skip";

  # The script and the eval gate shell out to git/jq/sed/awk/find/grep, so the
  # oneshot gets an explicit PATH instead of the user manager's minimal one.
  # `tack` comes from this system's nixpkgs pin, so the tool that rewrites the
  # lock is the one the running generation shipped. openssh is part of that
  # list because aurora is a git+ssh pin: `tack update` and the fetcher both
  # spawn ssh, and the timer must not depend on it sitting in the ambient PATH.
  bump = pkgs.writeShellApplication {
    name = "flake-bump-own";
    runtimeInputs = [
      pkgs.tack # tack update: resolve and lock the own pins
      config.nix.package # nix eval / nix build for the gates
      pkgs.bash # the live script's `#!/usr/bin/env bash`
      pkgs.git # branch/status/commit, the eval gate's tree hashing
      pkgs.jq # pins.lock.json revisions
      pkgs.coreutils # cp/mktemp/tail/sha256sum/readlink/stat
      pkgs.gnused # eval gate output trimming
      pkgs.gawk # the script's --help header
      pkgs.gnugrep # eval gate's file scans
      pkgs.findutils # eval gate's file discovery
      pkgs.openssh # ssh for the aurora git+ssh fetch
    ];
    # The checkout carries the script as 100644 and every other caller runs it
    # through bash, so exec the interpreter instead of the path.
    text = ''
      exec "${pkgs.bash}/bin/bash" "${cfg.repo}/tooling/scripts/flake-bump-own.sh"${args}
    '';
  };
in
lib.mkIf cfg.enable {
  systemd.user.services.flake-bump-own = {
    description = "Bump neg's own tack pins and commit .tack";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe bump;
      WorkingDirectory = cfg.repo;
      # A failing eval must not loop; the next weekly tick retries from HEAD.
      Restart = "no";
      # The eval of the whole toplevel is the only heavy work here, so it keeps
      # a generous per-unit ceiling instead of the tight background slice: a
      # 4G slice cap would OOM the gate rather than bound it.
      MemoryMax = "12G";
      MemorySwapMax = "4G";
    };
  };

  systemd.user.timers.flake-bump-own = {
    description = "Weekly bump of neg's own tack pins";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = cfg.calendar;
      Unit = "flake-bump-own.service";
      Persistent = false;
    };
  };
}
