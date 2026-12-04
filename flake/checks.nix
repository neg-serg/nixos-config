# Checks for parallel evaluation via nix-eval-jobs.
#
# Each check exercises an independent subset of the NixOS module tree.
# nix-eval-jobs dispatches every flake output attribute as a separate job,
# so adding checks here creates additional parallel eval units that run
# alongside nixosConfigurations, devShells, etc.
#
# Domain filter refactoring (Jul 2026):
#   modules/default.nix now accepts domainFilter via specialArgs, letting
#   evalModules checks restrict which module domains are imported (smaller
#   eval trees) while still using the host's filter.
# ---------------------------------------------------------------------------
{
  inputs,
  nixpkgs,
  self,
  mkSpecialArgs,
  ...
}:
pkgs:
let
  inherit (nixpkgs) lib;

  # Module arguments for the evalModules-based checks, built by the same
  # function the real hosts use (flake/nixos.nix mkSpecialArgs). The previous
  # hand-kept copy had drifted: no `opts` and a raw `self` as `filteredSource`.
  # `pkgs` is added here because lib.evalModules, unlike
  # lib.nixosSystem, does not inject it.
  mkStubArgs =
    domainFilter:
    mkSpecialArgs
    // {
      inherit domainFilter pkgs;
    };

  # Eval-only unit checks (lib/*-tests.nix) return { failures, checks, report }.
  # A clean run becomes a trivial runCommand; a failure aborts evaluation.
  mkOkCheck =
    name: t:
    if t.failures == [ ] then
      pkgs.runCommand "check-${name}" { } ''
        echo "check: ${name} OK (${toString (builtins.length t.checks)} assertions)"
        touch $out
      ''
    else
      builtins.throw "${name} check failures: ${t.report}";

  # Shared shape of the script gates below: bash and coreutils are always in
  # the environment, `deps` adds what the script itself shells out to, and the
  # caller splices the script body (it still owns any tree copies it needs).
  mkScriptCheck =
    name: deps: script:
    pkgs.runCommand "check-${name}"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.coreutils
        ]
        ++ deps;
      }
      ''
        ${script}
        touch $out
      '';

  # Both read-only text guards scan the same immutable snapshot. Keeping real
  # directories (rather than symlinks that find would skip) preserves scanning
  # without copying these trees into each check's TMPDIR.
  textCheckSource =
    let
      rootPrefix = (toString ../.) + "/";
    in
    builtins.path {
      name = "neg-text-check-source";
      path = ../.;
      filter =
        path: _type:
        let
          relative = lib.removePrefix rootPrefix (toString path);
        in
        lib.any (dir: relative == dir || lib.hasPrefix (dir + "/") relative) [
          "modules"
          "hosts"
          "overlays"
          "lib"
        ];
    };

in
{
  # ── Unit checks (pure nix, eval-only) ──────────────────────────────
  # lib/ru-keys.nix is the single source of truth for ЙЦУКЕН hotkey
  # duplicates; these assertions pin the table and every generator.
  "ru-keys" = mkOkCheck "ru-keys" (import ../lib/ru-keys-tests.nix { lib = nixpkgs.lib; });
  # kitty configs: every map carries --allow-fallback=shifted,ascii (that is what
  # serves the ru layout), action lines have no inline comments (kitty passes
  # everything after the action to it as arguments) and stay ASCII-only.
  "kitty-config" = mkOkCheck "kitty-config" (
    import ../lib/kitty-config-tests.nix { lib = nixpkgs.lib; }
  );

  # ── fzf opts guards ────────────────────────────────────────────────
  # fzf parses FZF_*_OPTS values as its own CLI options; a standalone '#'
  # token silently truncates them (regression: commit 5cd4942a dropped all
  # colors/binds). fzf-opts-guard pins the predicate, fzf-opts parses the
  # real trantor values with fzf itself.

  "fzf-opts-guard" = mkOkCheck "fzf-opts-guard" (import ../lib/fzf-opts-tests.nix);

  # ── disabledModules guard ─────────────────────────────────────────
  # nixpkgs matches an entry against module keys as a string and silently
  # ignores a miss, so a module that moved upstream stops being disabled while
  # the list still looks intentional. The suite resolves every entry against
  # the pinned nixpkgs (and rejects duplicates); see
  # lib/disabled-modules-tests.nix.

  "disabled-modules" = mkOkCheck "disabled-modules" (
    import ../lib/disabled-modules-tests.nix { inherit nixpkgs; }
  );

  # ── neg-helpers by-name resolver guard ─────────────────────────────
  # neg.tree / neg.find back the "address a file by name" convention, and
  # modules/default.nix no longer lists a single domain path (nameFilter does
  # the domain selection). The guard pins the conventions: extension stripping,
  # default.nix addressing its own directory, "_"-prefixed entries being
  # private, find throwing on a miss, nameFilter dropping by name.

  "neg-tree-guard" = mkOkCheck "neg-tree-guard" (import ../lib/neg-helpers-tests.nix);

  # ── feature flag guard ─────────────────────────────────────────────
  # `lib.neg.enabled "<path>"` reads features.<path>.enable; a path no module
  # declares silently reads false, so the gate dies quietly instead of failing
  # (regression: security.lockKernelModules was declared without `.enable`).
  # The option tree comes from the real host config, the paths from a text scan
  # of modules/ + hosts/ (lib/feature-flags-tests.nix).

  "feature-flags" =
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
            ../modules/core/default.nix
            ../modules/features
          ];
        }).options.features;
    in
    mkOkCheck "feature-flags" (
      import ../lib/feature-flags-tests.nix {
        inherit lib featuresOptions;
      }
    );

  "fzf-opts" =
    let
      vars = self.nixosConfigurations.trantor.config.environment.variables;
      fzfOpts =
        map
          (name: {
            inherit name;
            value = vars.${name};
          })
          [
            "FZF_DEFAULT_OPTS"
            "FZF_CTRL_R_OPTS"
            "FZF_CTRL_T_OPTS"
          ];
    in
    pkgs.runCommand "check-fzf-opts"
      {
        nativeBuildInputs = [ pkgs.fzf ];
      }
      (
        lib.concatMapStrings (o: ''
          echo "check: fzf parses ${o.name}"
          opts="$(cat ${pkgs.writeText "fzf-${o.name}" o.value})"
          # 1) every option must be valid — an unknown/invalid option makes fzf exit != 0
          printf 'probe\n' | FZF_DEFAULT_OPTS="$opts" fzf --filter=probe >/dev/null
          # 2) a standalone '#' comment would silently eat the appended sentinel
          #    (exit 0) — a clean string must reject it (exit != 0)
          if printf 'probe\n' | FZF_DEFAULT_OPTS="$opts --no-such-fzf-sentinel-xyz" fzf --filter=probe >/dev/null 2>&1; then
            echo "FAIL: ${o.name} contains a standalone '#' comment — fzf silently dropped the rest of the options" >&2
            exit 1
          fi
          echo "check: fzf opts ${o.name} OK"
        '') fzfOpts
        + ''
          touch $out
        ''
      );

  # ── lib.sh self-test ───────────────────────────────────────────────
  # scripts/dev/lib.sh is sourced by every lint gate and by the checks below;
  # scripts/dev/lib.test.sh pins its parallel, path and Python-venv helpers.
  # A broken helper fails `just check` instead of surfacing as a mysterious
  # lint failure later.

  "lib-self-test" = mkScriptCheck "lib-self-test" [ ] ''
    # Splice the whole scripts/dev dir so the test finds lib.sh next to itself.
    bash ${../scripts/dev}/lib.test.sh
  '';

  # Fake Nix proves all standard tier-B output modes share one eval, while
  # corruption and tree changes invalidate the canonical answer safely.
  "eval-gate-self-test" = mkScriptCheck "eval-gate-self-test" [ pkgs.git pkgs.jq ] ''
    bash ${../scripts/dev}/nixos-eval-gate.test.sh
  '';

  "build-toplevel-self-test" = mkScriptCheck "build-toplevel-self-test" [ pkgs.jq ] ''
    bash ${../scripts/dev}/build-toplevel.test.sh
  '';

  "llama-game-guard" =
    let
      gameGuard =
        self.nixosConfigurations.trantor.config.systemd.user.services.llama-swap-game-guard.serviceConfig.ExecStart;
    in
    mkScriptCheck "llama-game-guard" [ pkgs.procps pkgs.gnused ] ''
      bash ${../scripts/dev}/llama-game-guard.test.sh ${pkgs.procps}/bin/pgrep ${gameGuard}
    '';

  # A changed all-maid has one switch trigger. The upstream system unit remains
  # enabled for boot, while the user unit keeps its normal restart triggers.
  "maid-activation-single-trigger" =
    let
      trantor = self.nixosConfigurations.trantor.config;
      systemUnit = trantor.systemd.services.maid-system-activation;
      userUnit = trantor.systemd.user.services.maid-activation;
      valid =
        !systemUnit.restartIfChanged
        && systemUnit.enable
        && builtins.elem "multi-user.target" systemUnit.wantedBy
        && !(trantor.system.activationScripts ? maidForceRestart)
        && userUnit.restartIfChanged
        && userUnit.restartTriggers != [ ];
    in
    if valid then
      pkgs.runCommand "check-maid-activation-single-trigger" { } ''
        echo "maid activation: user restartTriggers and enabled multi-user boot safety net present"
        touch $out
      ''
    else
      throw "maid-activation needs user restartTriggers and an enabled boot-only system safety net";

  "rollout-safety-guidance" = mkScriptCheck "rollout-safety-guidance" [ pkgs.gnugrep ] ''
    if grep -Fq 'sudo nixos-rebuild' \
      ${../modules/user/nix-maid/sys/user-services/rollout-watch.nix} \
      ${../hosts/README.md}; then
      echo "unsafe nixos-rebuild instruction found" >&2
      exit 1
    fi
    grep -Fq 'switch-to-configuration switch' ${../modules/user/nix-maid/sys/user-services/rollout-watch.nix}
    grep -Fq 'just switch-sudo new-host' ${../hosts/README.md}
  '';

  # The own-input bump regression uses temporary git repositories and fake
  # nix/eval executables: it is offline and never touches the checked-out lock.
  "flake-bump-own-self-test" =
    mkScriptCheck "flake-bump-own-self-test"
      [
        pkgs.git
        pkgs.gnused
        pkgs.jq
      ]
      ''
        bash ${../scripts/dev}/flake-bump-own.test.sh
      '';

  # A failed disable write must still be followed by a re-enable. This is the
  # ENODEV path taken when the xHCI controller dies while the GLM adapter is
  # connected; exiting between the writes leaves usb5-port1 disabled forever.
  "genlc-usb-recovery" =
    let
      recovery =
        (import ../hosts/trantor/hardware/system.nix {
          inherit pkgs;
          # Only genlcUsbRecovery is evaluated; it does not consume host config.
          config = { };
        }).genlcUsbRecovery;
    in
    mkScriptCheck "genlc-usb-recovery" [ ] ''
      sysfs="$TMPDIR/sys"
      port="$sysfs/bus/pci/devices/0000:7c:00.4/usb5/5-0:1.0/usb5-port1"
      mkdir -p "$port" "$sysfs/bus/usb/devices"
      printf '0002\n' > "$sysfs/bus/pci/devices/0000:7c:00.4/usb5/idProduct"
      ln -s /dev/full "$port/disable"

      # Fail the disable write, then restore a writable port and the adapter
      # during the two-second power-off delay. The fixed helper writes 0 and
      # discovers the adapter; the old helper exits before either can happen.
      (
        sleep 6
        rm "$port/disable"
        printf '1\n' > "$port/disable"
        adapter="$sysfs/bus/usb/devices/5-1"
        mkdir -p "$adapter"
        printf '1781\n' > "$adapter/idVendor"
        printf '0e39\n' > "$adapter/idProduct"
      ) &
      fixture_pid=$!

      set +e
      GENLC_USB_SYSFS_ROOT="$sysfs" \
        GENLC_USB_RETRY_FILE="$TMPDIR/retry-after" \
        ${recovery}/bin/genlc-usb-recovery
      recovery_status=$?
      set -e
      wait "$fixture_pid"

      [ "$recovery_status" -eq 0 ]
      [ "$(<"$port/disable")" = 0 ]

      # If the controller also rejects the re-enable write, port recovery cannot
      # succeed. The helper must reset only this PCI function through PM, rebind
      # xhci_hcd, and discover the adapter instead of exiting into a tight loop.
      xhci_sysfs="$TMPDIR/xhci-sys"
      xhci_controller="$xhci_sysfs/bus/pci/devices/0000:7c:00.4"
      xhci_port="$xhci_controller/usb5/5-0:1.0/usb5-port1"
      xhci_driver="$xhci_sysfs/bus/pci/drivers/xhci_hcd"
      mkdir -p "$xhci_port" "$xhci_sysfs/bus/usb/devices" "$xhci_driver"
      printf '0002\n' > "$xhci_controller/usb5/idProduct"
      printf 'bus\n' > "$xhci_controller/reset_method"
      printf '%s' "" > "$xhci_controller/reset"
      printf '%s' "" > "$xhci_driver/unbind"
      printf '%s' "" > "$xhci_driver/bind"
      ln -s /dev/full "$xhci_port/disable"

      (
        while [ ! -s "$xhci_controller/reset" ]; do
          sleep 0.1
        done
        adapter="$xhci_sysfs/bus/usb/devices/5-1"
        mkdir -p "$adapter"
        printf '1781\n' > "$adapter/idVendor"
        printf '0e39\n' > "$adapter/idProduct"
      ) &
      reset_fixture_pid=$!

      set +e
      GENLC_USB_SYSFS_ROOT="$xhci_sysfs" \
        GENLC_USB_RETRY_FILE="$TMPDIR/xhci-retry-after" \
        ${recovery}/bin/genlc-usb-recovery
      reset_status=$?
      set -e
      if kill -0 "$reset_fixture_pid" 2>/dev/null; then
        kill "$reset_fixture_pid"
      fi
      wait "$reset_fixture_pid" 2>/dev/null || true

      [ "$reset_status" -eq 0 ]
      [ "$(<"$xhci_controller/reset_method")" = pm ]
      [ "$(<"$xhci_controller/reset")" = 1 ]
      [ "$(<"$xhci_driver/unbind")" = 0000:7c:00.4 ]
      [ "$(<"$xhci_driver/bind")" = 0000:7c:00.4 ]
    '';

  # Read-only model queries must not create their target directory.
  "audio-cpp-read-only" = mkScriptCheck "audio-cpp-read-only" [ ] ''
    work="$TMPDIR/audio-cpp-read-only"
    mkdir -p "$work"
    set +e
    bash ${../scripts/dev}/audio-cpp-models.sh --check --dir "$work/missing"
    check_rc=$?
    set -e
    [ "$check_rc" -eq 1 ]
    [ ! -e "$work/missing" ]
    bash ${../scripts/dev}/audio-cpp-models.sh --dry-run --dir "$work/dry-missing"
    [ ! -e "$work/dry-missing" ]
  '';

  # ── dsh-worktree guard ─────────────────────────────────────────────
  # rust-pkgs/local-bin-tools' dsh-worktree creates real git worktrees outside
  # the repository so parallel dsh sessions never fight over the working copy. The
  # guard pins the contract: trees stay out of the main checkout's `git status`,
  # each carries its own branch, and a dirty tree is not removed without
  # --force. It runs against a throwaway repository in $TMPDIR.

  "dsh-worktree-guard" = mkScriptCheck "dsh-worktree" [ pkgs.git ] ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    # Splice the whole scripts/dev dir so the gate finds lib.sh next to itself.
    bash ${../scripts/dev}/check-dsh-worktree.sh ${pkgs.neg.local-bin-tools}/bin/dsh-worktree
  '';

  # ── dsh-statusline guard ───────────────────────────────────────────
  # rust-pkgs/local-bin-system (dsh-statusline) is the content half of the status
  # line: session JSON on stdin, one line on stdout. The guard pins the protocol
  # subset (branch, dirty counts, context from ratio or tokens/max, turn), the
  # worktree naming, DSH_STATUSLINE_PARTS, and that a missing field degrades
  # instead of printing an empty line.

  "dsh-statusline-guard" = mkScriptCheck "dsh-statusline" [ pkgs.git pkgs.jq ] ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    # Splice the whole scripts/dev dir so the gate finds lib.sh next to itself.
    bash ${../scripts/dev}/check-dsh-statusline.sh ${pkgs.neg.local-bin-system}/bin/dsh-statusline
  '';

  # ── nix wrapper guard ──────────────────────────────────────────────
  # modules/user/nix-maid/cli/local-bin/bin/nix is the ~/.local/bin shim that keeps `nix …` usable
  # inside the DSH workspace-write sandbox, where $HOME is read-only and nix
  # cannot open its fetcher locks under ~/.cache/nix. The guard pins the
  # conditionality (a writable cache root stays untouched), the argument
  # passthrough, the warning when no scratch cache is usable, and the 127 on a
  # missing real binary — a shim that silently swallows nix would be worse than
  # the original error.

  "nix-wrapper-guard" = mkScriptCheck "nix-wrapper" [ ] ''
    # Splice the whole scripts/dev dir so the gate finds lib.sh next to itself.
    bash ${../scripts/dev}/check-nix-wrapper.sh ${../modules/user/nix-maid/cli/local-bin/bin/nix}
  '';

  # ── switch patch guard ─────────────────────────────────────────────
  # The patched switch binary and this guard now ship from
  # github:neg-serg/nixos-pkgs, the recipe's owning repository (the same move as
  # rom and camilladsp). The gate stays here because this tree is where the
  # patched binary is activated, and the fingerprint is shell text inside a Rust
  # string: a rebase can silently restore shell interpolation, open a
  # user-controlled FIFO/device as root, or retain a stale stamp across an
  # unhashable/failed switch. The input's own flake runs the same script as
  # `checks.<system>.switch-patch-guard`.

  "switch-patch-guard" = mkScriptCheck "switch-patch-guard" [ pkgs.gnugrep ] ''
    bash ${inputs.neg-pkgs}/packages/switch-to-configuration-ng/check-patch.sh \
      ${inputs.neg-pkgs}/packages/switch-to-configuration-ng/switch-to-configuration-ng-skip-unchanged-user-switch.patch
  '';

  # ── security regression gates ─────────────────────────────────────
  # The static half: firewall scope and the argv/queue contracts of the
  # notification helpers. These hold in every generation, so they are ungated.

  # The generated-script half lives in "security-regressions-rollout": it
  # exercises the real watcher and the root switch script with only their
  # network/privileged edges stubbed. Missing state may check and build, but must
  # never reach systemctl; an exact match with the running toplevel is the one
  # safe way to bootstrap. The same gate pins the root-owned agent lock,
  # unprivileged Telegram queue reads and the net1-only RFC1918 exceptions.

  "security-regressions" = mkScriptCheck "security-regressions" [ pkgs.gnugrep ] ''
    fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

    firewall=${../files/net/firewall-extra.sh}
    unscoped=$(grep -E 'dport (10810|2222|5900)' "$firewall" | grep -v -- '-i net1' || true)
    [ -z "$unscoped" ] || fail "proxy/VM firewall rule without net1: $unscoped"
    [ "$(grep -cE 'dport (10810|2222|5900)' "$firewall")" = 9 ] || fail "proxy/VM rule count changed"
    [ "$(grep -c 'dport 53317' "$firewall")" = 6 ] || fail "LocalSend rule count changed"
    if grep 'dport 53317' "$firewall" | grep -q -- '-i net1'; then
      fail "LocalSend must remain available on any LAN"
    fi

    telegram=${../hosts/trantor/telegram/send.sh}
    minibbs=${../modules/servers/minibbs/default.nix}
    rollout=${../modules/user/nix-maid/sys/user-services/rollout-watch.nix}
    agent=${../modules/security/agent-switch.nix}
    if grep -nE 'chat_id=\$CHAT_ID|text=\$text|bot\$TOKEN' "$telegram"; then
      fail "Telegram credential or body returned to curl argv"
    fi
    if grep -nE 'TELEGRAM_SEND_PLAIN=1 "\$SEND" "\$msg"|"\$SEND" "\$1"|telegram\.sender\} "' \
      ${../hosts/trantor/notify/digest.sh} \
      ${../hosts/trantor/notify/netops-vpn-watch.sh} \
      ${../hosts/trantor/services/telegram-units.nix}; then
      fail "an internal Telegram caller returned to message argv instead of --stdin"
    fi
    if grep -nE -- '--arg t "\$body"|Authorization: Bearer \$token|-d "\$payload"' "$minibbs"; then
      fail "Minibbs credential or body returned to process argv"
    fi
    if grep -nE '^[[:space:]]*(head|tail).*"\$msg"|"\$sender" "\$title"' "$rollout"; then
      fail "Telegram drain reopened a queue file as root or used message argv"
    fi
    grep -q 'setpriv --reuid "\$queue_user"' "$rollout" || fail "queue reader does not drop root"

    if grep -q 'exec 9> "\$work/lock"' "$agent"; then
      fail "agent lock followed a symlinkable path in the user-owned work directory"
    fi
    grep -q '/run/nixos-agent-rollout.lock' "$agent" || fail "root-owned agent lock path is missing"

    echo "check: firewall, notification and queue security regressions OK"
  '';

  # Only meaningful while the mechanism exists: features.security.agentSwitch
  # builds nixos-agent-switch, features.system.rolloutWatch builds the watcher.
  # With either flag off the gate asserts the mechanism is really absent instead
  # of failing on a missing unit.

  "security-regressions-rollout" =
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
      '';

  # ── agent-switch recipe contract ───────────────────────────────────
  # The manual recipe must not report launcher success when the worker refused,
  # failed, or never verified the requested current-system. It must also stop
  # before starting the launcher when the switch request cannot be written.
  # The fixture extracts the real recipe and stubs systemctl; no unit is started.

  "agent-switch-recipe" =
    mkScriptCheck "agent-switch-recipe"
      [
        pkgs.just
        pkgs.gnused
        pkgs.gawk
      ]
      ''
        bash ${../scripts/dev}/check-agent-switch-recipe.sh ${../Justfile}
      '';

  # ── dsh-TUI registry pins ──────────────────────────────────────────
  # SEC-002: the host patches the external caretaker's three `latest` lookups
  # and caret install specs to exact versions. Keep the generated script honest;
  # bump these strings together with pinnedPluginVersions in dsh-tui.nix.

  "dsh-tui-registry-pins" =
    let
      caretaker =
        self.nixosConfigurations.trantor.config.systemd.user.services.dsh-tui-refresh.serviceConfig.ExecStart;
    in
    mkScriptCheck "dsh-tui-registry-pins" [ pkgs.gnugrep ] ''
      set -eu
      script=${caretaker}
      grep -Fq 'TUI_WANT="0.20.2"' "$script"
      grep -Fq 'FS_WANT="0.9.95"' "$script"
      grep -Fq 'FP_WANT="0.4.0"' "$script"
      grep -Fq 'install_profile_plugin "@deepseek-harness-tui/dsh-tui@0.20.2"' "$script"
      grep -Fq 'install_profile_plugin "dsh-free-search@0.9.95"' "$script"
      grep -Fq 'install_profile_plugin "dsh-find-plugin@0.4.0"' "$script"
      if grep -Fq 'registry_version ' "$script"; then
        echo "SEC-002: caretaker still performs a registry-latest lookup" >&2
        exit 1
      fi
      echo "check: dsh-TUI registry versions are pinned"
    '';

  # ── nix-maid app directory guard ───────────────────────────────────
  # modules/user/nix-maid/apps/default.nix imports sibling directories via
  # neg.importDir { includeDirs = true; }, which skips any directory without a
  # default.nix. That makes data and plugin-bundle directories safe by default
  # (no deny-list). The guard pins the contract: the importDir call, and the
  # default.nix existence check inside lib/neg-helpers.nix that backs the skip.
  # A hand-rolled builtins.readDir filter would import every entry and break
  # evaluation with "Path '.../apps/<name>/default.nix' does not exist".

  "nix-maid-app-dirs-guard" = mkScriptCheck "nix-maid-app-dirs" [ pkgs.gnugrep ] ''
    # Splice the whole scripts/dev dir so the gate finds lib.sh next to itself.
    bash ${../scripts/dev}/check-nix-maid-app-dirs.sh \
      ${../modules/user/nix-maid/apps} \
      ${../lib/neg-helpers.nix}
  '';

  # ── Relative-path guard ────────────────────────────────────────────
  # modules/, hosts/ and overlays/ reach repo files through config.lib.neg.*,
  # neg.rooted or the injected `paths` resolver — never by
  # counting `../..` segments, which break when the file *or* the caller moves
  # and say nothing about what they point at. The guard runs the same script
  # `just lint` runs, on a copy of the three trees, and accepts a deliberate
  # exception only via a `# allow-relative: <reason>` /
  # `# allow-relative-file: <reason>` marker.

  # `nix flake check` evaluates the flake outputs but not every package's
  # derivation graph; force each drvPath so a broken callPackage in overlays/
  # fails the check set instead of waiting for the first build.
  "packages-eval" =
    let
      system = pkgs.stdenv.hostPlatform.system;
      packages = self.packages.${system};
    in
    builtins.deepSeq (builtins.mapAttrs (_: p: p.drvPath) packages) (
      pkgs.runCommand "check-packages-eval" { } ''
        echo "check: ${toString (builtins.length (builtins.attrNames packages))} flake packages evaluate"
        touch $out
      ''
    );

  # lib/package-checks.nix gates alias generation on package availability; a
  # renamed package silently drops the alias (btm -> bottom was exactly that).
  # Force every guard and fail on a stale one.
  "package-checks" =
    let
      guards = import ../lib/package-checks.nix { inherit pkgs; };
      missing = builtins.filter (name: !guards.${name}) (builtins.attrNames guards);
    in
    if missing == [ ] then
      pkgs.runCommand "check-package-checks" { } ''
        echo "check: all ${toString (builtins.length (builtins.attrNames guards))} package guards resolve"
        touch $out
      ''
    else
      throw "stale package guards in lib/package-checks.nix: ${builtins.concatStringsSep ", " missing}";

  "relative-paths-guard" = mkScriptCheck "relative-paths" [ pkgs.findutils pkgs.gawk ] ''
    test -f ${textCheckSource}/modules/user/nix-maid/hyprland/main.nix
    test -f ${textCheckSource}/hosts/trantor/default.nix
    test -f ${textCheckSource}/overlays/default.nix
    bash ${../scripts/dev}/check-relative-paths.sh ${textCheckSource}

    # A planted violation must still fail; a silently empty scan cannot pass.
    fixture="$TMPDIR/relative-negative"
    mkdir -p "$fixture"/{modules,hosts,overlays}
    printf '{ }\n' > "$fixture/hosts/ok.nix"
    printf '{ }\n' > "$fixture/overlays/ok.nix"
    printf 'bad = ../../flake.nix;\n' > "$fixture/modules/bad.nix"
    if bash ${../scripts/dev}/check-relative-paths.sh "$fixture" > "$TMPDIR/relative-negative.log" 2>&1; then
      echo "relative-paths negative control was not rejected" >&2
      exit 1
    fi
    grep -F "modules/bad.nix" "$TMPDIR/relative-negative.log" > /dev/null
    echo "relative-paths negative control: rejected"
  '';

  # Same class, the other absolute: `$HOME`-relative paths written as
  # /home/<user> instead of config.lib.neg.homeDir (modules, hosts, lib).
  "absolute-home-guard" = mkScriptCheck "absolute-home" [ pkgs.findutils pkgs.gawk ] ''
    test -f ${textCheckSource}/modules/user/nix-maid/hyprland/main.nix
    test -f ${textCheckSource}/hosts/trantor/default.nix
    test -f ${textCheckSource}/lib/on-demand-app.nix
    bash ${../scripts/dev}/check-absolute-home.sh ${textCheckSource}

    fixture="$TMPDIR/absolute-home-negative"
    mkdir -p "$fixture"/{modules,hosts,lib}
    printf '{ }\n' > "$fixture/hosts/ok.nix"
    printf '{ }\n' > "$fixture/lib/ok.nix"
    printf 'home = "/home/alice/file";\n' > "$fixture/modules/bad.nix"
    if bash ${../scripts/dev}/check-absolute-home.sh "$fixture" > "$TMPDIR/absolute-home-negative.log" 2>&1; then
      echo "absolute-home negative control was not rejected" >&2
      exit 1
    fi
    grep -F "modules/bad.nix" "$TMPDIR/absolute-home-negative.log" > /dev/null
    echo "absolute-home negative control: rejected"
  '';

  # Neovim must not fall back to ./nvim.log when the state log is inaccessible.
  # Use the configured log destination and a read-only state file to reproduce
  # the DSH sandbox condition without depending on the host's home directory.
  "neovim-no-cwd-log" =
    let
      trantor = self.nixosConfigurations.trantor.config;
      nvim = lib.findFirst (
        p: (p.pname or "") == "neovim"
      ) (throw "Neovim is missing from trantor") trantor.environment.systemPackages;
    in
    mkScriptCheck "neovim-no-cwd-log" [ nvim ] ''
      set -eu
      export HOME="$TMPDIR/home"
      export XDG_RUNTIME_DIR="$TMPDIR/runtime"
      export XDG_STATE_HOME="$TMPDIR/state"
      mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME/nvim/logs"
      chmod 700 "$XDG_RUNTIME_DIR"
      state_log="$XDG_STATE_HOME/nvim/logs/nvim.log"
      : > "$state_log"
      chmod 444 "$state_log"
      cd "$TMPDIR"
      env -u NVIM_LOG_FILE nvim --clean --headless '+qa'
      test ! -e "$TMPDIR/nvim.log"
    '';

  # ── Text gates from `just lint`, promoted into the flake ────────────
  # Same scripts the lint recipe runs; wired here so `nix flake check`
  # (the CI entry point) covers them too instead of relying on just.
  # Each cd into the root they are given and only need grep (the palette
  # gate also runs the dircolors file through the real parsers).

  "package-annotations-guard" = mkScriptCheck "package-annotations" [ pkgs.gnugrep ] ''
    mkdir -p "$TMPDIR/repo"
    cp -r ${../modules} "$TMPDIR/repo/modules"
    bash ${../scripts/dev}/check-package-annotations.sh "$TMPDIR/repo"
  '';

  # Execute the shared retry helper against a fake hyprctl, including a
  # success-after-retry case and a timeout, and pin all three callers to it.
  "hyprland-plugin-retry" = import ../modules/user/nix-maid/hyprland/plugin-load-test.nix {
    inherit pkgs;
    mainFile = ../modules/user/nix-maid/hyprland/main.nix;
  };

  "hyprland-vars-guard" = mkScriptCheck "hyprland-vars" [ pkgs.gnugrep ] ''
    mkdir -p "$TMPDIR/repo/files/gui"
    cp -r ${../files/gui/hypr} "$TMPDIR/repo/files/gui/hypr"
    bash ${../scripts/dev}/check-hyprland-vars.sh "$TMPDIR/repo"
  '';

  # The shell palette gate feeds the dircolors file to the real parsers as well
  # as comparing the two colour tables. A line they reject — a bare `bashrc` or
  # `@.service` — leaves LS_COLORS empty in every fresh shell: uutils aborts the
  # whole file, GNU silently drops the line, and the guard's own awk parser
  # skipped both, so nothing failed until a new terminal window came up
  # colourless. Both binaries are passed in *and required*, so the gate cannot
  # degrade to a no-op if an attribute moves.
  "shell-palette" = mkScriptCheck "shell-palette" [ pkgs.gnugrep pkgs.gawk ] ''
    mkdir -p "$TMPDIR/repo/files/shell/dircolors"
    cp ${../files/shell/dircolors/dircolors} "$TMPDIR/repo/files/shell/dircolors/dircolors"
    cp -r ${../files/shell/zsh-native-syntax} "$TMPDIR/repo/files/shell/zsh-native-syntax"
    DIRCOLORS_PARSERS="${pkgs.coreutils}/bin/dircolors:${pkgs.uutils-coreutils-noprefix}/bin/dircolors" \
      DIRCOLORS_PARSERS_REQUIRED=1 \
      bash ${../scripts/dev}/check-shell-palette.sh "$TMPDIR/repo"
  '';
}
