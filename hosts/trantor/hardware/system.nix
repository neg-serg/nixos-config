# Literal host-system data for host 'trantor', kept out of hardware.nix so that
# file stays wiring: NIC link names, kexec helpers, the MT6639 BT firmware blob.
# Data only: named attrs are read by hardware.nix, so a `services.udev` or
# `systemd.services` block here would be merged into nothing.
{
  pkgs,
  config,
}:
let
  # Load the NixOS profile into kexec from helpers before systemctl kexec runs:
  # systemd 262's systemctl preloads an ESP default entry itself, which makes
  # nixpkgs' prepare-kexec skip its own kexec --load. Leaves amdgpu bound so
  # kernel_kexec() -> device_shutdown() runs amdgpu_pci_shutdown() instead of
  # the old 41 s flip-timeout unbind (kexec-prepare-gpu) after final.target.
  kexecLoad = pkgs.writeShellApplication {
    name = "kexec-load";
    runtimeEnv = {
      KEXEC_TRACE_BIN = "${kexecKmsgTrace}/bin/kexec-kmsg-trace";
      KEXEC_TRACE_DEVICE = kexecTraceDevice;
      KEXEC_TRACE_OVERLAY = kexecInitrdOverlay;
    };
    runtimeInputs = [
      pkgs.coreutils # readlink for resolving the system profile symlink
      pkgs.kexec-tools # kexec --load / --unload
      pkgs.util-linux # logger for pre-jump kexec load diagnostics in journal
    ];
    text = builtins.readFile ./scripts/kexec-load.sh;
  };
  # Statically linked initramfs shim: snapshots new-kernel ring buffer to raw disk
  # from inside initrd before exec'ing original /init (launched via rdinit).
  kexecInitShim = pkgs.stdenv.mkDerivation {
    pname = "kexec-init-shim";
    version = "1";
    src = ./scripts/kexec-init-shim.c;
    dontUnpack = true;
    buildInputs = [ pkgs.glibc.static ]; # static libc.a for self-contained initramfs binary
    buildPhase = ''
      $CC -static -O2 -s -o kexec-init-shim "$src"
    '';
    installPhase = ''
      mkdir -p $out/bin
      cp kexec-init-shim $out/bin/kexec-init-shim
    '';
  };
  kexecInitrdOverlay =
    pkgs.runCommand "kexec-init-shim-overlay"
      {
        nativeBuildInputs = [ pkgs.python3 ]; # cpio newc writer runtime
      }
      ''
        python3 ${./scripts/make-shim-cpio.py} ${kexecInitShim}/bin/kexec-init-shim > $out
      '';
  # Last 16 MiB of the random-key swap partition (same PARTUUID as swapDevices):
  # mkswap only touches the header page and swap never allocates 490+ GiB on 64 GiB
  # RAM, so a 64 KiB trace block there survives reset without touching filesystems.
  kexecTraceDevice = "/dev/disk/by-partuuid/4d2585cf-07cf-4ad8-aa52-3c62d780cd03";
  kexecKmsgTrace = pkgs.writeTextFile {
    name = "kexec-kmsg-trace";
    executable = true;
    destination = "/bin/kexec-kmsg-trace";
    text = "#!${pkgs.python3}/bin/python3\n" + builtins.readFile ./scripts/kexec-kmsg-trace.py;
  };
in
{
  inherit kexecLoad;
  inherit kexecKmsgTrace kexecTraceDevice kexecInitrdOverlay;
  # Controlled diagnostic probe: kexec the profile kernel with NO initrd so it
  # must panic at VFS mount after efi_pstore is registered; panic=10 reboots into
  # UEFI automatically, and panic kmsg lands in EFI pstore for next-boot replay.
  kexecProbeNoInitrd = pkgs.writeShellApplication {
    name = "kexec-probe-noinitrd";
    runtimeInputs = [
      pkgs.coreutils # readlink and id
      pkgs.kexec-tools # kexec --load / --unload
      pkgs.util-linux # logger for probe journal trail
    ];
    text = ''
      if [ "$(id -u)" -ne 0 ] && [ -z "''${KEXEC_PROBE_SKIP_SYSCTL:-}" ]; then
        echo "usage: sudo kexec-probe-noinitrd [KERNEL_BZIMAGE]" >&2
        exit 1
      fi
      prof_src="''${KEXEC_PROBE_PROFILE:-/nix/var/nix/profiles/system}"
      kexec_bin="''${KEXEC_PROBE_KEXEC:-kexec}"
      sysctl_bin="''${KEXEC_PROBE_SYSTEMCTL:-${config.systemd.package}/bin/systemctl}"
      loaded_file="''${KEXEC_PROBE_LOADED_FILE:-/sys/kernel/kexec_loaded}"
      p=$(readlink -f "$prof_src")
      kpath="''${1:-$p/kernel}"
      raw_params=()
      read -r -a raw_params < "$p/kernel-params" || true
      params=()
      for w in "''${raw_params[@]}"; do
        case "$w" in
          quiet | loglevel=* | systemd.show_status=false | rd.systemd.show_status=false) ;;
          *) params+=("$w") ;;
        esac
      done
      params+=(
        "init=/nonexistent-probe-init"
        loglevel=7
        ignore_loglevel
        earlycon=efifb
        console=tty0
        panic=10
      )
      cmdline="''${params[*]}"
      if [ "$(<"$loaded_file")" = 1 ]; then
        "$kexec_bin" --unload
      fi
      # No --initrd: forces VFS root-mount panic after all device initcalls run.
      "$kexec_bin" --load "$kpath" --append="$cmdline"
      if [ "$(<"$loaded_file")" != 1 ]; then
        echo "kexec-probe-noinitrd: kernel failed to load into kexec" >&2
        exit 1
      fi
      if [ -n "''${KEXEC_PROBE_SKIP_SYSCTL:-}" ]; then
        : # test mode skips live sysctl writes
      else
        printf 'Y\n' > /sys/module/printk/parameters/always_kmsg_dump || true
        printf '7 4 1 7\n' > /proc/sys/kernel/printk || true
      fi
      logger -t kexec-probe "no-initrd probe loaded for kernel=$kpath, calling systemctl kexec"
      exec "$sysctl_bin" kexec
    '';
  };
  # Rename NICs to stable names via systemd-networkd link files
  networkLinks = {
    "10-net0" = {
      matchConfig.MACAddress = "a0:ad:9f:7e:4b:4e";
      linkConfig.Name = "net0";
    };
    "10-net1" = {
      matchConfig.MACAddress = "a0:ad:9f:7e:4b:4f";
      linkConfig.Name = "net1";
    };
  };

  # Export non-root ZFS pools before kexec so the new kernel imports them cleanly.
  # Runs after umount.target (see prepare-kexec in hardware.nix); zpool is a store
  # path because prepare-kexec's PATH only carries kexec-tools and coreutils.
  kexecPrepareZfs = pkgs.writeShellScript "kexec-prepare-zfs" ''
    for pool in gamez zero; do
      if ${config.boot.zfs.package}/sbin/zpool list "$pool" >/dev/null 2>&1; then
        ${config.boot.zfs.package}/sbin/zpool export "$pool" 2>/dev/null || true
      fi
    done
  '';

  # Build as the invoking user (private aurora pin is git+ssh), set profile and
  # bootloader entries without switching live units, then preload kexec and run
  # systemctl kexec (--no-kexec stops after setting profile, for kexec-close).
  kexecRebuild = pkgs.writeShellApplication {
    name = "kexec-rebuild";
    runtimeInputs = [
      pkgs.bash # interpreter for build-toplevel.sh
      pkgs.coreutils # id and readlink
    ];
    text = ''
      usage="usage: kexec-rebuild [--verbose] [--no-kexec]"
      for arg in "$@"; do
        case "$arg" in
          --verbose|--no-kexec) ;;
          -h|--help)
            echo "$usage"
            exit 0
            ;;
          *)
            echo "$usage" >&2
            exit 2
            ;;
        esac
      done

      # Re-exec as the desktop user when called via sudo so git+ssh fetches work.
      if [ "$(id -u)" -eq 0 ]; then
        if [ -z "''${SUDO_USER:-}" ] || [ "$SUDO_USER" = root ]; then
          echo "kexec-rebuild: run from a user session (or via sudo from it)" >&2
          exit 1
        fi
        exec /run/wrappers/bin/sudo -u "$SUDO_USER" -- "$0" "$@"
      fi

      build_args=""
      do_kexec=1
      for arg in "$@"; do
        case "$arg" in
          --verbose) build_args="--verbose" ;;
          --no-kexec) do_kexec=0 ;;
        esac
      done

      export PATH="/run/current-system/sw/bin:$PATH"
      repo=/etc/nixos
      cd "$repo"
      echo "=== Building trantor toplevel ==="
      bash "$repo/tooling/scripts/build-toplevel.sh" "$repo" trantor "$build_args"
      out="$(readlink -f "$repo/result")"

      echo "=== Setting boot profile to $out (no live unit switch) ==="
      /run/wrappers/bin/sudo ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system --set "$out"
      /run/wrappers/bin/sudo env NIXOS_INSTALL_BOOTLOADER=1 "$out/bin/switch-to-configuration" boot

      if [ "$do_kexec" -eq 0 ]; then
        exit 0
      fi
      echo "=== Preloading kexec kernel from $out ==="
      /run/wrappers/bin/sudo ${kexecLoad}/bin/kexec-load "$out"
      echo "=== Kexec'ing into new generation ==="
      exec /run/wrappers/bin/sudo ${config.systemd.package}/bin/systemctl kexec
    '';
  };

  # Close GUI windows gracefully before kexec/reboot (apps get their normal close
  # request, not SIGKILL). Aborts if any window stays open past --timeout unless
  # --force. A root helper started over a FIFO before closing survives terminal
  # close and needs no further sudo once windows are gone.
  kexecClose =
    let
      finishHelper = pkgs.writeShellScript "kexec-close-finish" ''
        trap "" HUP
        action="''${1:-}"
        if [ "$action" != kexec ] && [ "$action" != reboot ]; then
          exit 2
        fi
        # Bound the read so a killed caller never leaves a stuck root process.
        IFS= read -r -t 300 cmd || exit 1
        if [ "$cmd" != go ]; then
          exit 0
        fi
        # Preload only after window close (abort leaves no image in kexec) and
        # before systemctl; log to journal because terminal may be closing.
        if [ "$action" = kexec ]; then
          ${pkgs.util-linux}/bin/logger -t kexec-close "loading kexec image from system profile"
          if ! ${kexecLoad}/bin/kexec-load; then
            ${pkgs.util-linux}/bin/logger -t kexec-close "kexec load failed; system left running"
            exit 1
          fi
          ${pkgs.util-linux}/bin/logger -t kexec-close "kexec image loaded; running systemctl kexec"
        fi
        ${config.systemd.package}/bin/systemctl "$action"
        rc=$?
        if [ "$rc" -ne 0 ] && [ "$action" = kexec ]; then
          ${kexecLoad}/bin/kexec-load --unload || true
          ${pkgs.util-linux}/bin/logger -t kexec-close "systemctl kexec failed; unloaded kexec image"
        fi
        exit "$rc"
      '';
    in
    pkgs.writeShellApplication {
      name = "kexec-close";
      runtimeInputs = [
        pkgs.coreutils # id, mktemp, mkfifo, sleep, rm, rmdir
        pkgs.jq # filter hyprctl clients JSON and track remaining windows
        pkgs.libnotify # notify-send on abort when the terminal window closed
        pkgs.util-linux # logger into systemd journal
      ];
      text = ''
        hyprctl_bin="${config.programs.hyprland.package}/bin/hyprctl"
        usage="usage: kexec-close [--reboot] [--rebuild] [--force] [--all] [--timeout SEC] [--verbose]"
        action=kexec
        rebuild=0
        force=0
        all_workspaces=0
        timeout_sec=15
        verbose=0

        while [ "$#" -gt 0 ]; do
          case "$1" in
            --reboot) action=reboot ;;
            --rebuild) rebuild=1 ;;
            --force) force=1 ;;
            --all) all_workspaces=1 ;;
            --verbose) verbose=1 ;;
            --timeout)
              if [ "$#" -lt 2 ]; then
                echo "$usage" >&2
                exit 2
              fi
              timeout_sec="$2"
              shift
              ;;
            -h|--help)
              echo "$usage"
              exit 0
              ;;
            *)
              echo "$usage" >&2
              exit 2
              ;;
          esac
          shift
        done

        case "$timeout_sec" in
          ""|*[!0-9]*|0)
            echo "kexec-close: --timeout must be a positive integer (seconds)" >&2
            exit 2
            ;;
        esac

        if [ "$(id -u)" -eq 0 ]; then
          echo "kexec-close: run from your desktop user shell (it calls sudo itself)" >&2
          exit 1
        fi

        # Build and set the boot profile before closing anything so a failed
        # build never leaves the user with a closed desktop and no switch.
        if [ "$rebuild" -eq 1 ]; then
          echo "=== Building and setting boot profile before closing windows ==="
          if [ "$verbose" -eq 1 ]; then
            kexec-rebuild --no-kexec --verbose
          else
            kexec-rebuild --no-kexec
          fi
        fi

        # Authenticate sudo while the terminal is still open for a password prompt.
        /run/wrappers/bin/sudo -v

        work_dir="$(mktemp -d /tmp/kexec-close.XXXXXX)"
        fifo="$work_dir/fifo"
        mkfifo "$fifo"
        log_file="$(mktemp /tmp/kexec-close.XXXXXX.log)"
        # Open read-write so neither side blocks on FIFO open.
        exec 3<>"$fifo"
        /run/wrappers/bin/sudo -n "${finishHelper}" "$action" <&3 &
        helper_pid=$!
        if ! kill -0 "$helper_pid" 2>/dev/null; then
          echo "kexec-close: failed to start privileged helper" >&2
          exec 3>&- 2>/dev/null || true
          rm -f "$fifo"
          rmdir "$work_dir" 2>/dev/null || true
          exit 1
        fi

        printf 'kexec-close: log file is %s\n' "$log_file"
        trap "" HUP
        exec </dev/null >>"$log_file" 2>&1
        cleanup() {
          exec 3>&- 2>/dev/null || true
          rm -f "$fifo"
          rmdir "$work_dir" 2>/dev/null || true
        }
        logger -t kexec-close "starting action=$action rebuild=$rebuild force=$force timeout=$timeout_sec log=$log_file"

        if [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -x "$hyprctl_bin" ]; then
          if [ "$all_workspaces" -eq 1 ]; then
            all_json=true
          else
            all_json=false
          fi
          clients_json="$("$hyprctl_bin" clients -j 2>/dev/null || echo '[]')"
          targets_json="$(jq -c --argjson all "$all_json" '[.[] | select(.mapped == true) | select($all or (.workspace.name | startswith("special:") | not)) | .address]' <<< "$clients_json")"
          mapfile -t addrs < <(jq -r '.[]' <<< "$targets_json")
          if [ "''${#addrs[@]}" -gt 0 ]; then
            echo "Closing ''${#addrs[@]} window(s), timeout ''${timeout_sec}s..."
            for addr in "''${addrs[@]}"; do
              "$hyprctl_bin" dispatch closewindow "address:$addr" >/dev/null 2>&1 || true
            done
            steps=$((timeout_sec * 2))
            remaining_json="[]"
            for ((step = 0; step < steps; step++)); do
              remaining_json="$("$hyprctl_bin" clients -j 2>/dev/null | jq -c --argjson targets "$targets_json" '[.[] | select(.address as $a | $targets | index($a)) | {address, class, title, workspace: .workspace.name}]' 2>/dev/null || echo '[]')"
              if [ "$(jq 'length' <<< "$remaining_json")" -eq 0 ]; then
                break
              fi
              sleep 0.5
            done
            remaining_count="$(jq 'length' <<< "$remaining_json")"
            if [ "$remaining_count" -ne 0 ]; then
              open_list="$(jq -r '.[] | "- \(.class) [\(.workspace)]: \(.title)"' <<< "$remaining_json")"
              if [ "$force" -eq 0 ]; then
                echo "Aborted without reboot/kexec: $remaining_count window(s) still open:" >&2
                echo "$open_list" >&2
                echo "Close them (or answer their save prompts) and re-run, or pass --force." >&2
                logger -t kexec-close "aborted: $remaining_count windows still open"
                notify-send -u critical "kexec-close: aborted, $remaining_count window(s) still open" "$open_list" 2>/dev/null || true
                printf 'abort\n' >&3 2>/dev/null || true
                cleanup
                exit 1
              fi
              echo "Warning: continuing with $remaining_count window(s) still open (--force)" >&2
            fi
          fi
        else
          echo "No Hyprland session detected, skipping window close"
        fi

        logger -t kexec-close "sending go for $action"
        printf 'go\n' >&3 2>/dev/null || true
        cleanup
        exit 0
      '';
    };

  # The Genelec GLM adapter intermittently fails USB enumeration with error -71
  # and disappears until its physical port is power-cycled. Poll the VID/PID
  # rather than genlc's user socket so recovery also works before login. Limit a
  # failed recovery burst to three cycles and back off for 15 minutes: an
  # unplugged adapter must not leave the port toggling forever.
  genlcUsbRecovery = pkgs.writeShellApplication {
    name = "genlc-usb-recovery";
    runtimeInputs = [
      pkgs.coreutils # date, rm and sleep for recovery delays and backoff state
    ];
    text = builtins.readFile ./scripts/genlc-usb-recovery.sh;
  };

  # MediaTek MT6639/MT7927 BT RAM code, not in linux-firmware yet: btmtk asks for
  # mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin on dev_id 0x6639. Extracted
  # from the ASUS mtkwlan.dat via jetm/mediatek-mt7927-dkms extract_firmware.py;
  # sha256 669c5c99a0c59c85c1285d3d1b8b31915c2d31341a2244f4eddcbfd60ffbbc76.
  # compressFirmware = false: the xz wrapper hash-prefixes single-file package
  # names, which trips Nix's "output not allowed to refer" check.
  firmwareBlob = pkgs.runCommand "mt6639-bt-firmware" { compressFirmware = false; } ''
    mkdir -p $out/lib/firmware/mediatek/mt7927
    # Explicit dest name: the imported store path keeps a hash prefix in its
    # basename, but the driver requests the plain filename.
    cp ${config.lib.neg.path "files/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin"} \
      $out/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin
  '';

  # No MT7927 ASPM quirk here. The out-of-tree mt7927 module needed L1 off to keep
  # the card on the bus, but the in-tree mt7925e does not: "pcie_aspm=off"
  # (hardware/kernel.nix) already disables L1, and with ASPM disabled the kernel
  # creates no link/* attributes at all, so the old udev rule had nothing to write
  # (it also matched 0x7927 while the card enumerates as 14c3:6639).

  # mt7925e hands the chip to two firmware low-power states whose wake-up ends in
  # "driver own failed" and a card that drops off the bus. Both are driver debugfs
  # knobs: `runtime-pm` (pm->enable_user) and `deep-sleep` (pm->ds_enable_user);
  # writing 0 pins the chip awake, which is free on a desktop PSU. They appear at
  # /sys/kernel/debug/ieee80211/<wiphy>/mt76/ once the wiphy registers
  # (mt7925_init_debugfs(), mt7925/debugfs.c:308,314) and last until module unload.
  mt7925PmOff = pkgs.writeShellApplication {
    name = "mt7925-disable-pm";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./scripts/mt7925-disable-pm.sh;
  };
}
