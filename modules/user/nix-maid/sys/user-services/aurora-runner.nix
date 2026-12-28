{
  pkgs,
  lib,
  config,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;
  homeDir = "/var/lib/aurora-ci";

  # Runners are repository-scoped to neg-serg/aurora; two jobs at once is the
  # measured sweet spot (three concurrent builds slowed the gate from 22s to 92s).
  # They run under their own system uid, not neg, so job code is denied:
  #   - polkit agentSwitch (its rule matches subject.user == mainUser only);
  #   - /home/neg keys, SOPS age key and ssh-agent sockets (ProtectHome=true also
  #     hides /run/user), and writes to /etc/nixos (ProtectSystem="strict").
  # All GitHub/git inputs of aurora's flake.lock and Cargo.lock are fetched over
  # public HTTPS tarballs or crates.io (no git+ssh inputs, Cargo.lock has no git
  # sources, submodule aurora-ui is public); actions/checkout authenticates the
  # private repo itself with GITHUB_TOKEN.
  runners = {
    aurora-ci-runner = {
      root = "${homeDir}/runner-1";
      oldSubdir = ".github-runner";
    };
    aurora-ci-runner-2 = {
      root = "${homeDir}/runner-2";
      oldSubdir = ".github-runner-2";
    };
  };

  # Reuse the already-built runner package in the local store (out-link target of
  # .nix-runner). Attaching its .drv via appendContext gives a real derivation
  # reference (GC-rooted, realised from store) without rebuilding the .NET/LLVM
  # chain that pkgs.github-runner would pull from this nixpkgs pin.
  runnerDrv = "/nix/store/5scrkiqbnqh3rg66p6k9psxapkzh4h6k-github-runner-2.338.2.drv";
  runnerPkg =
    builtins.appendContext "/nix/store/lzh10gg3qcp7aw42whmcr67xbb6iwhfc-github-runner-2.338.2"
      {
        ${runnerDrv} = {
          outputs = [ "out" ];
        };
      };
  runnerBin = "${runnerPkg}/bin/run.sh";

  # Clean git environment: no user `url.git@github.com:.insteadOf` SSH rewrite and
  # no user credential helpers/pagers; checkout configures its own repo auth.
  gitConfig = pkgs.writeText "aurora-ci-gitconfig" "[user]\n\tname = aurora-ci\n\temail = aurora-ci@localhost\n[init]\n\tdefaultBranch = main\n";

  # rust-toolchain.toml pins 1.98.1; keep rustup's default on the same toolchain.
  rustupSettings = pkgs.writeText "aurora-ci-rustup-settings.toml" "version = \"12\"\ndefault_toolchain = \"1.98.1-x86_64-unknown-linux-gnu\"\n";

  # One-time additive seeding of runner registration and tool caches into the
  # new home (never deletes or moves anything in /home/neg). Env seams allow
  # running the exact script in an unprivileged flake check.
  migrateScript = pkgs.writeShellScript "aurora-ci-runner-migrate" ''
    set -euo pipefail
    CORE="${pkgs.coreutils}/bin"
    JQ="${pkgs.jq}/bin/jq"
    SYSTEMCTL="''${AURORA_CI_SYSTEMCTL:-${pkgs.systemd}/bin/systemctl}"
    OLD_BASE="''${AURORA_CI_OLD_BASE:-/home/neg}"
    BASE_HOME="''${AURORA_CI_BASE_HOME:-${homeDir}}"
    OWNER="''${AURORA_CI_OWNER:-aurora-ci}"
    GROUP="''${AURORA_CI_GROUP:-aurora-ci}"
    SKIP_CHOWN="''${AURORA_CI_SKIP_CHOWN:-0}"

    "$CORE/install" -d -m 0700 "$BASE_HOME"

    # Copy runner credentials only when new root has no .runner yet, so rotated
    # broker credentials in the live state are never overwritten later.
    while IFS=: read -r sub oldSub; do
      [ -n "$sub" ] || continue
      new_root="$BASE_HOME/$sub"
      old_root="$OLD_BASE/$oldSub"
      "$CORE/install" -d -m 0700 "$new_root"
      if [ ! -f "$new_root/.runner" ] && [ -f "$old_root/.runner" ]; then
        for f in .runner .credentials .credentials_rsaparams .env; do
          if [ -f "$old_root/$f" ]; then
            "$CORE/cp" -p "$old_root/$f" "$new_root/$f"
          fi
        done
        # Runner 1 had an absolute workFolder inside /home/neg; make both relative
        # to the new RUNNER_ROOT. .path is intentionally NOT copied (it hardcodes
        # /home/neg shell paths); the unit's PATH is used instead.
        "$JQ" '.workFolder = "_work"' "$new_root/.runner" > "$new_root/.runner.tmp"
        "$CORE/mv" "$new_root/.runner.tmp" "$new_root/.runner"
        for f in .runner .credentials .credentials_rsaparams .env; do
          [ ! -f "$new_root/$f" ] || "$CORE/chmod" 0600 "$new_root/$f"
        done
      fi
    done <<'EOF'
    runner-1:.github-runner
    runner-2:.github-runner-2
    EOF

    # Seed the 1.98.1 toolchain and cargo registry cache once. $HOME/.local/share/
    # rustup and cargo are the exact paths tools/dev-env.sh auto-detects.
    RUST_HOME="$BASE_HOME/.local/share/rustup"
    CARGO_HOME_DIR="$BASE_HOME/.local/share/cargo"
    TC="1.98.1-x86_64-unknown-linux-gnu"
    "$CORE/install" -d -m 0700 "$RUST_HOME/toolchains" "$CARGO_HOME_DIR"
    OLD_RUST="$OLD_BASE/.local/share/rustup"
    if [ ! -d "$RUST_HOME/toolchains/$TC" ] && [ -d "$OLD_RUST/toolchains/$TC" ]; then
      "$CORE/cp" -a --reflink=auto "$OLD_RUST/toolchains/$TC" "$RUST_HOME/toolchains/$TC"
      if [ -f "$OLD_RUST/update-hashes/$TC" ]; then
        "$CORE/install" -d -m 0700 "$RUST_HOME/update-hashes"
        "$CORE/cp" -a --reflink=auto "$OLD_RUST/update-hashes/$TC" "$RUST_HOME/update-hashes/$TC"
      fi
    fi
    "$CORE/cp" ${rustupSettings} "$RUST_HOME/settings.toml"
    if [ ! -d "$CARGO_HOME_DIR/registry" ] && [ -d "$OLD_BASE/.local/share/cargo/registry" ]; then
      "$CORE/cp" -a --reflink=auto "$OLD_BASE/.local/share/cargo/registry" "$CARGO_HOME_DIR/registry"
    fi
    "$CORE/chmod" -R u+w "$RUST_HOME" "$CARGO_HOME_DIR"

    if [ "$SKIP_CHOWN" != "1" ]; then
      "$CORE/chown" -R "$OWNER:$GROUP" "$BASE_HOME"
    fi

    # Old user services must not keep polling GitHub alongside the system units.
    # -M neg@ works from root without touching HOME or XDG_RUNTIME_DIR (checked
    # against live user manager with is-active). NixOS switch removes their
    # /etc/systemd/user links, so they do not come back at next login.
    "$SYSTEMCTL" -M neg@ --user stop aurora-ci-runner.service aurora-ci-runner-2.service >/dev/null 2>&1 || true
    "$SYSTEMCTL" -M neg@ --user daemon-reload >/dev/null 2>&1 || true
  '';

  mkRunner =
    name:
    { root, ... }:
    systemdUser.mkSystemService {
      description = "GitHub Actions runner for neg-serg/aurora (${name}, uid aurora-ci)";
      presets = [ "restartAlways" ];
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      environment = {
        RUNNER_ROOT = root;
        HOME = homeDir;
        PATH = lib.mkForce "/run/current-system/sw/bin:/usr/bin:/bin";
        GIT_CONFIG_GLOBAL = "${gitConfig}";
        LANG = "C.UTF-8";
      };
      serviceConfig = {
        User = "aurora-ci";
        Group = "aurora-ci";
        # Only device groups needed by audio/GPU CI tests (/dev/snd is 0660
        # audio, /dev/dri/card1 is 0660 video, renderD128 is 0666). Never wheel.
        SupplementaryGroups = [
          "audio"
          "video"
        ];
        WorkingDirectory = root;
        ExecStart = runnerBin;
        RestartSec = 10;
        # Broker session delete can hang during shutdown; 4s bounds the stop
        # deadline (a missed delete is harmless on reconnect).
        TimeoutStopSec = "4s";
        UMask = "0077";

        NoNewPrivileges = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ homeDir ];
        PrivateTmp = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
      };
    };
in
if
  !(builtins.pathExists runnerBin && builtins.pathExists "${runnerPkg}/lib/github-runner/run.sh")
then
  throw "aurora-runner: pinned runner package missing in /nix/store (${runnerPkg}); re-create .nix-runner out-link first"
else
  {
    users.groups.aurora-ci = { };
    users.users.aurora-ci = {
      isSystemUser = true;
      group = "aurora-ci";
      home = homeDir;
      createHome = false;
      shell = pkgs.bash;
      description = "Isolated GitHub Actions runner account for neg-serg/aurora";
    };

    # Old neg-owned user unit definitions are simply absent here, so NixOS removes
    # their /etc/systemd/user links on switch; migration stops running instances.
    # TimeoutStopSec applies via daemon-reload; don't bounce runners on live switch.
    systemd.services = lib.mapAttrs (_: svc: svc // { restartIfChanged = false; }) (
      builtins.mapAttrs mkRunner runners
    );

    system.activationScripts.auroraCiRunnerMigration = lib.stringAfter [ "users" ] ''
      if [ -d /run/current-system ]; then
        ${migrateScript}
      fi
    '';
  }
