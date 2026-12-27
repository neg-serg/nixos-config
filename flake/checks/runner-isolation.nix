{
  pkgs,
  lib,
  self,
  mkScriptCheck,
  ...
}:
# Gates CI runner isolation (runners as system user aurora-ci outside agentSwitch
# polkit and wheel, ProtectHome/ProtectSystem) and executes the packaged migration
# script twice on fixture dirs to prove additive copy, workFolder rewrite,
# permissions, systemctl stop calls and idempotency on rotated credentials.
let
  trantor = self.nixosConfigurations.trantor.config;
  sysRunners = [
    trantor.systemd.services.aurora-ci-runner
    trantor.systemd.services.aurora-ci-runner-2
  ];
  activationText = trantor.system.activationScripts.auroraCiRunnerMigration.text;
  scriptMatches = lib.concatMap (
    l:
    let
      m = builtins.match "[[:space:]]*(/nix/store/[a-z0-9]{32}-aurora-ci-runner-migrate)[[:space:]]*" l;
    in
    if m == null then [ ] else m
  ) (lib.splitString "\n" activationText);
  migratePath = if scriptMatches == [ ] then "" else builtins.head scriptMatches;
  # match strips string context; re-attach activationText's context so the build
  # sandbox gets the realised script in /nix/store (Nix only mounts context deps).
  scriptWithCtx = builtins.appendContext migratePath (builtins.getContext activationText);

  checks = [
    {
      ok = migratePath != "" && builtins.length scriptMatches == 1;
      msg = "could not extract packaged aurora-ci-runner-migrate path from activation script";
    }
    {
      ok = lib.all (
        u:
        (u.serviceConfig.User or "") == "aurora-ci"
        && (u.serviceConfig.Group or "") == "aurora-ci"
        && (u.serviceConfig.ProtectHome or false) == true
        && (u.serviceConfig.ProtectSystem or "") == "strict"
        && (u.serviceConfig.NoNewPrivileges or false) == true
        && (u.serviceConfig.PrivateTmp or false) == true
      ) sysRunners;
      msg = "both runner system units must run as User=aurora-ci with ProtectHome, strict ProtectSystem and NoNewPrivileges";
    }
    {
      ok =
        !(trantor.systemd.user.services ? aurora-ci-runner)
        && !(trantor.systemd.user.services ? aurora-ci-runner-2);
      msg = "neg-owned user runner unit definitions must be removed";
    }
    {
      ok =
        (trantor.users.users.aurora-ci.isSystemUser or false) == true
        && (trantor.users.users.aurora-ci.group or "") == "aurora-ci"
        && (trantor.users.users.aurora-ci.extraGroups or [ ]) == [ ]
        && !(lib.elem "aurora-ci" (trantor.users.groups.wheel.members or [ ]));
      msg = "aurora-ci must be a system user with empty extraGroups and never in wheel";
    }
    {
      ok = lib.all (
        u:
        (u.environment.HOME or "") == "/var/lib/aurora-ci"
        && !(lib.hasInfix "/home/" (u.environment.PATH or ""))
        && !(lib.hasInfix "/home/" (u.serviceConfig.ExecStart or ""))
      ) sysRunners;
      msg = "runner HOME, PATH and ExecStart must not reference /home/neg";
    }
  ];
  failures = builtins.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "runner-isolation eval failures: ${lib.concatMapStringsSep "; " (c: c.msg) failures}"
else
  mkScriptCheck "runner-isolation"
    [
      pkgs.jq # verify .runner JSON workFolder rewrite
      pkgs.gnugrep # assert systemctl stub log contents
    ]
    ''
      fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
      MIGRATE="${scriptWithCtx}"
      [ -x "$MIGRATE" ] || fail "packaged migration script not executable: $MIGRATE"

      OLD="$TMPDIR/oldhome"
      DST="$TMPDIR/newhome"
      mkdir -p "$OLD/.github-runner" "$OLD/.github-runner-2" \
        "$OLD/.local/share/rustup/toolchains/1.98.1-x86_64-unknown-linux-gnu" \
        "$OLD/.local/share/rustup/update-hashes" \
        "$OLD/.local/share/cargo/registry/cache" \
        "$OLD/.ssh"

      printf 'PRIVATE-SENTINEL-DO-NOT-COPY\n' > "$OLD/.ssh/id_ecdsa"
      for sub in .github-runner .github-runner-2; do
        # Include UTF-8 BOM as GitHub runner writes into .runner
        printf '\xef\xbb\xbf{"workFolder": "/home/neg/stale/_work", "agentId": 7}\n' > "$OLD/$sub/.runner"
        printf 'OLD-CREDENTIAL-VALUE\n' > "$OLD/$sub/.credentials"
        printf 'RSA-PARAMS\n' > "$OLD/$sub/.credentials_rsaparams"
        printf 'LANG=en_US.UTF-8\n' > "$OLD/$sub/.env"
        printf '/home/neg/.local/bin\n' > "$OLD/$sub/.path"
      done
      echo 'rustc-binary' > "$OLD/.local/share/rustup/toolchains/1.98.1-x86_64-unknown-linux-gnu/rustc"
      chmod 0444 "$OLD/.local/share/rustup/toolchains/1.98.1-x86_64-unknown-linux-gnu/rustc"
      echo 'hash' > "$OLD/.local/share/rustup/update-hashes/1.98.1-x86_64-unknown-linux-gnu"
      echo 'crate-pkg' > "$OLD/.local/share/cargo/registry/cache/demo.crate"

      STUB="$TMPDIR/systemctl-stub"
      LOG="$TMPDIR/systemctl.log"
      printf '#!${pkgs.bash}/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$LOG" > "$STUB"
      chmod +x "$STUB"

      run_migrate() {
        AURORA_CI_OLD_BASE="$OLD" \
          AURORA_CI_BASE_HOME="$DST" \
          AURORA_CI_SKIP_CHOWN=1 \
          AURORA_CI_SYSTEMCTL="$STUB" \
          "$MIGRATE"
      }

      run_migrate || fail "first migration run failed"

      [ "$(stat -c '%a' "$DST")" = "700" ] || fail "base home must be mode 0700"
      for sub in runner-1 runner-2; do
        [ -d "$DST/$sub" ] || fail "$sub root missing"
        [ "$(stat -c '%a' "$DST/$sub")" = "700" ] || fail "$sub root must be mode 0700"
        [ -f "$DST/$sub/.runner" ] || fail "$sub .runner missing"
        [ -f "$DST/$sub/.credentials" ] || fail "$sub .credentials missing"
        [ -f "$DST/$sub/.credentials_rsaparams" ] || fail "$sub .credentials_rsaparams missing"
        [ ! -f "$DST/$sub/.path" ] || fail "$sub .path must not be copied (contains /home/neg paths)"
        [ "$(stat -c '%a' "$DST/$sub/.runner")" = "600" ] || fail "$sub .runner must be mode 0600"
        [ "$(stat -c '%a' "$DST/$sub/.credentials")" = "600" ] || fail "$sub .credentials must be mode 0600"
        [ "$(jq -r '.workFolder' "$DST/$sub/.runner")" = "_work" ] || fail "$sub workFolder not rewritten to _work"
        [ "$(jq -r '.agentId' "$DST/$sub/.runner")" = "7" ] || fail "$sub agentId not preserved"
        [ "$(cat "$DST/$sub/.credentials")" = "OLD-CREDENTIAL-VALUE" ] || fail "$sub credentials content mismatch"
      done

      grep -q 'default_toolchain = "1.98.1-x86_64-unknown-linux-gnu"' "$DST/.local/share/rustup/settings.toml" \
        || fail "rustup settings.toml default toolchain is not 1.98.1"
      [ -w "$DST/.local/share/rustup/toolchains/1.98.1-x86_64-unknown-linux-gnu/rustc" ] \
        || fail "copied toolchain binary must be writable by runner owner"
      [ -f "$DST/.local/share/rustup/update-hashes/1.98.1-x86_64-unknown-linux-gnu" ] \
        || fail "update-hashes file not copied"
      [ -f "$DST/.local/share/cargo/registry/cache/demo.crate" ] || fail "cargo registry cache not seeded"
      grep -F -q 'stop aurora-ci-runner.service aurora-ci-runner-2.service' "$LOG" \
        || fail "migration did not stop old user runner services"

      # Second run must never overwrite rotated live runner credentials
      printf 'ROTATED-LIVE-CRED\n' > "$DST/runner-1/.credentials"
      run_migrate || fail "second migration run failed"
      [ "$(cat "$DST/runner-1/.credentials")" = "ROTATED-LIVE-CRED" ] \
        || fail "second run overwrote rotated live credentials in destination"
      [ "$(cat "$OLD/.github-runner/.credentials")" = "OLD-CREDENTIAL-VALUE" ] \
        || fail "migration modified source credentials in /home/neg"

      echo "check: CI runner uid/filesystem isolation and migration idempotency OK"
    ''
