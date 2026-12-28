{
  lib,
  pkgs,
  self,
  mkScriptCheck,
  ...
}:
# kexec on trantor must preload the NixOS profile itself before systemctl kexec
# (systemd 262 autoloads an ESP default entry first otherwise) and must not
# unbind amdgpu from prepare-kexec (kernel_kexec already runs device_shutdown).

let
  cfg = self.nixosConfigurations.trantor.config;
  systemData = import ../../hosts/trantor/hardware/system.nix {
    inherit pkgs;
    config = cfg;
  };
  kexecLoad = systemData.kexecLoad or pkgs.coreutils; # fallback lacks bin/kexec-load for RED
  execStartPre = lib.concatStringsSep " " (
    map toString cfg.systemd.services.prepare-kexec.serviceConfig.ExecStartPre
  );
in
mkScriptCheck "kexec-prepare"
  [
    pkgs.gnugrep # grep -F fixed-string assertions on generated scripts and mock logs
  ]
  ''
      case "${execStartPre}" in
        *kexec-prepare-gpu*)
          echo "FAIL: prepare-kexec still runs the GPU unbind hook" >&2
          exit 1
          ;;
      esac
      case "${execStartPre}" in
        *kexec-prepare-zfs*) ;;
        *)
          echo "FAIL: prepare-kexec lost the ZFS pool export hook" >&2
          exit 1
          ;;
      esac

      kexec_load_pkg=${kexecLoad}
      kexec_load_bin="$kexec_load_pkg/bin/kexec-load"
      if [ ! -x "$kexec_load_bin" ]; then
        echo "FAIL: systemData.kexecLoad helper is missing" >&2
        exit 1
      fi

      # Mock kexec records invocations and maintains a fake kexec_loaded flag.
      mock_dir="$TMPDIR/mock"
      mkdir -p "$mock_dir" "$TMPDIR/sysfs"
      sysfs_file="$TMPDIR/sysfs/kexec_loaded"
      mock_bin="$mock_dir/kexec"
      printf '%s\n' \
        '#!${pkgs.bash}/bin/bash' \
        'printf "%s\n" "$*" >> "$MOCK_LOG"' \
        'case " $* " in' \
        '  *" --unload "*) printf "0\n" > "$KEXEC_LOAD_SYSFS" ;;' \
        '  *" --load "*)' \
        '    if [ -f "$MOCK_FAIL_FLAG" ]; then exit 9; fi' \
        '    if [ ! -f "$MOCK_NO_LOAD_FLAG" ]; then printf "1\n" > "$KEXEC_LOAD_SYSFS"; fi' \
        '    ;;' \
        'esac' > "$mock_bin"
      chmod +x "$mock_bin"

      # Profile with kernel-params lacking a trailing newline (matches NixOS format).
      real_profile="$TMPDIR/profile"
      mkdir -p "$real_profile"
      touch "$real_profile/kernel" "$real_profile/initrd" "$real_profile/init"
      printf 'quiet loglevel=2 zfs.zfs_arc_max=123 systemd.show_status=false' \
        > "$real_profile/kernel-params"
      ln -s "$real_profile" "$TMPDIR/profile-link"

      export MOCK_LOG="$TMPDIR/calls.log"
      export KEXEC_LOAD_SYSFS="$sysfs_file"
      export KEXEC_LOAD_BIN="$mock_bin"
      export MOCK_FAIL_FLAG="$TMPDIR/fail"
      export MOCK_NO_LOAD_FLAG="$TMPDIR/noload"

      # Case 1: replaces a stale preloaded kernel with the resolved profile image.
      printf '1\n' > "$sysfs_file"
      "$kexec_load_bin" "$TMPDIR/profile-link"
      [ "$(<"$sysfs_file")" = 1 ]
      mapfile -t calls < "$MOCK_LOG"
      [ "''${#calls[@]}" -eq 2 ]
    [ "''${calls[0]}" = "--unload" ]
    case "''${calls[1]}" in
      "--load $real_profile/kernel --initrd=$real_profile/initrd --append="*)
        ;;
        *)
          echo "FAIL: unexpected kexec load argv: ''${calls[1]}" >&2
          exit 1
          ;;
      esac
    append=''${calls[1]#*--append=}
      case " $append " in
        *" quiet "*) echo "FAIL: quiet kept in kexec cmdline" >&2; exit 1 ;;
        *" loglevel=2 "*) echo "FAIL: loglevel=2 kept in kexec cmdline" >&2; exit 1 ;;
        *" systemd.show_status=false "*) echo "FAIL: show_status=false kept" >&2; exit 1 ;;
      esac
      for required in \
        "init=$real_profile/init" \
        "zfs.zfs_arc_max=123" \
        "earlycon=efifb" \
        "loglevel=7" \
        "ignore_loglevel" \
        "panic=20" \
        "nmi_watchdog=1,panic" \
        "softlockup_panic=1" \
        "hung_task_panic=1" \
        "sysctl.kernel.watchdog=1" \
        "sysctl.kernel.hung_task_timeout_secs=45"; do
        case " $append " in
          *" $required "*) ;;
          *)
            echo "FAIL: missing cmdline token: $required" >&2
            exit 1
            ;;
        esac
      done

      # Case 2: a failed kexec --load exits non-zero.
      printf '0\n' > "$sysfs_file"
      touch "$MOCK_FAIL_FLAG"
      set +e
      "$kexec_load_bin" "$real_profile" >/dev/null 2>&1
      fail_rc=$?
      set -e
      rm -f "$MOCK_FAIL_FLAG"
      [ "$fail_rc" -ne 0 ]

      # Case 3: kexec exiting 0 without setting kexec_loaded is still a failure.
      touch "$MOCK_NO_LOAD_FLAG"
      set +e
      "$kexec_load_bin" "$real_profile" >/dev/null 2>&1
      noload_rc=$?
      set -e
      rm -f "$MOCK_NO_LOAD_FLAG"
      [ "$noload_rc" -ne 0 ]

      # Case 4: missing initrd fails before invoking kexec at all.
      rm -f "$real_profile/initrd"
      before_calls=$(wc -l < "$MOCK_LOG")
      set +e
      "$kexec_load_bin" "$real_profile" >/dev/null 2>&1
      missing_rc=$?
      set -e
      after_calls=$(wc -l < "$MOCK_LOG")
      [ "$missing_rc" -ne 0 ]
      [ "$before_calls" = "$after_calls" ]

      # Case 5: both entry points invoke the preloader before systemctl.
      kr_real=$(grep -r -F -l "$kexec_load_pkg" ${systemData.kexecRebuild} | head -n 1)
      if [ -z "$kr_real" ]; then
        echo "FAIL: kexec-rebuild does not call the preloader" >&2
        exit 1
      fi
      kr_load_line=$(grep -n -F "$kexec_load_bin" "$kr_real" | head -n 1 | cut -d: -f1)
      kr_sysctl_line=$(grep -n -F 'systemctl kexec' "$kr_real" | tail -n 1 | cut -d: -f1)
      [ -n "$kr_load_line" ] && [ -n "$kr_sysctl_line" ] && [ "$kr_load_line" -lt "$kr_sysctl_line" ]

      fh_real=$(grep -r -o -h '/nix/store/[a-z0-9]\+-kexec-close-finish' ${systemData.kexecClose} | head -n 1)
      [ -n "$fh_real" ] && [ -f "$fh_real" ]
      grep -F -q "$kexec_load_bin" "$fh_real"
    grep -F -q 'kexec load failed' "$fh_real"
    fh_sysctl_line=$(grep -n -F 'systemctl "$action"' "$fh_real" | head -n 1 | cut -d: -f1)
    fh_load_line=$(grep -n -F "$kexec_load_bin" "$fh_real" | head -n 1 | cut -d: -f1)
    [ -n "$fh_sysctl_line" ] && [ -n "$fh_load_line" ] && [ "$fh_load_line" -lt "$fh_sysctl_line" ]

    # Execute finishHelper branches against mock kexec-load, logger and systemctl.
    fh_text=$(<"$fh_real")
    mock_kl="$mock_dir/kexec-load"
    mock_logger="$mock_dir/logger"
    mock_systemctl="$mock_dir/systemctl"
    printf '%s\n' \
      '#!${pkgs.bash}/bin/bash' \
      'printf "%s\n" "$*" >> "$FH_KL_LOG"' \
      'exit "$FH_KL_RC"' > "$mock_kl"
    printf '%s\n' \
      '#!${pkgs.bash}/bin/bash' \
      'printf "%s\n" "$*" >> "$FH_LOGGER_LOG"' \
      'exit 0' > "$mock_logger"
    printf '%s\n' \
      '#!${pkgs.bash}/bin/bash' \
      'printf "%s\n" "$*" >> "$FH_SYSTEMCTL_LOG"' \
      'exit "$FH_SYSTEMCTL_RC"' > "$mock_systemctl"
    chmod +x "$mock_kl" "$mock_logger" "$mock_systemctl"

    fh_text=''${fh_text//'${kexecLoad}/bin/kexec-load'/"$mock_kl"}
    fh_text=''${fh_text//'${pkgs.util-linux}/bin/logger'/"$mock_logger"}
    fh_text=''${fh_text//'${cfg.systemd.package}/bin/systemctl'/"$mock_systemctl"}
    fh_test="$mock_dir/finish-helper-test"
    printf '%s\n' "$fh_text" > "$fh_test"
    chmod +x "$fh_test"

    export FH_KL_LOG="$TMPDIR/fh-kl.log"
    export FH_LOGGER_LOG="$TMPDIR/fh-logger.log"
    export FH_SYSTEMCTL_LOG="$TMPDIR/fh-systemctl.log"
    export FH_KL_RC=0 FH_SYSTEMCTL_RC=0

    run_fh() {
      rm -f "$FH_KL_LOG" "$FH_LOGGER_LOG" "$FH_SYSTEMCTL_LOG"
      set +e
      printf '%s\n' "$1" | "$fh_test" "$2" >/dev/null 2>&1
      fh_rc=$?
      set -e
    }

    run_fh go reboot
    [ "$fh_rc" -eq 0 ]
    [ "$(<"$FH_SYSTEMCTL_LOG")" = reboot ]
    [ ! -e "$FH_KL_LOG" ]

    run_fh go kexec
    [ "$fh_rc" -eq 0 ]
    [ "$(<"$FH_KL_LOG")" = "" ]
    [ "$(wc -l < "$FH_KL_LOG")" -eq 1 ]
    [ "$(<"$FH_SYSTEMCTL_LOG")" = kexec ]

    FH_KL_RC=1
    run_fh go kexec
    [ "$fh_rc" -eq 1 ]
    [ ! -e "$FH_SYSTEMCTL_LOG" ]

    FH_KL_RC=0
    FH_SYSTEMCTL_RC=1
    run_fh go kexec
    [ "$fh_rc" -eq 1 ]
    [ "$(tail -n 1 "$FH_KL_LOG")" = "--unload" ]
    [ "$(wc -l < "$FH_KL_LOG")" -eq 2 ]

    run_fh abort kexec
    [ "$fh_rc" -eq 0 ]
    [ ! -e "$FH_KL_LOG" ]
    [ ! -e "$FH_SYSTEMCTL_LOG" ]
  ''
