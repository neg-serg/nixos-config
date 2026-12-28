kexec_bin=${KEXEC_LOAD_BIN:-kexec}
kexec_loaded_file=${KEXEC_LOAD_SYSFS:-/sys/kernel/kexec_loaded}
kexec_printk_file=${KEXEC_LOAD_PRINTK_FILE:-/proc/sys/kernel/printk}
kexec_kmsg_always_file=${KEXEC_LOAD_KMSG_ALWAYS_FILE:-/sys/module/printk/parameters/always_kmsg_dump}

read_loaded() {
  local v=""
  if [[ -r "$kexec_loaded_file" ]]; then
    read -r v < "$kexec_loaded_file" || true
  fi
  printf '%s' "${v:-0}"
}

if [[ "${1:-}" == "--unload" ]]; then
  if [[ "$(read_loaded)" == 1 ]]; then
    "$kexec_bin" --unload
  fi
  if [[ -w "$kexec_printk_file" ]]; then
    printf '2 4 1 7\n' > "$kexec_printk_file" || true
  fi
  if [[ -w "$kexec_kmsg_always_file" ]]; then
    printf 'N\n' > "$kexec_kmsg_always_file" || true
  fi
  exit 0
fi

profile=${1:-/nix/var/nix/profiles/system}
p=$(readlink -f "$profile")
for f in "$p/kernel" "$p/initrd" "$p/kernel-params" "$p/init"; do
  if [[ ! -e "$f" ]]; then
    printf 'kexec-load: missing %s\n' "$f" >&2
    exit 1
  fi
done

raw_params=()
# kernel-params is written without a trailing newline: tolerate read's rc 1.
read -r -a raw_params < "$p/kernel-params" || true
params=()
for w in "${raw_params[@]}"; do
  case "$w" in
    quiet | loglevel=* | systemd.show_status=false | rd.systemd.show_status=false) ;;
    *) params+=("$w") ;;
  esac
done
if [[ ${#params[@]} -eq 0 ]]; then
  printf 'kexec-load: kernel-params is empty in %s\n' "$p" >&2
  exit 1
fi

# Verbose EFI early console plus bounded self-recovery: panics and lockups dump
# kmsg to EFI pstore (CONFIG_EFI_VARS_PSTORE=y) and emergency-reboot into UEFI
# after 20 s. sysctl.kernel.watchdog re-enables detectors after nowatchdog.
params+=(
  "init=$p/init"
  earlycon=efifb
  console=tty0
  loglevel=7
  ignore_loglevel
  systemd.show_status=true
  rd.systemd.show_status=true
  panic=20
  "nmi_watchdog=1,panic"
  softlockup_panic=1
  hung_task_panic=1
  # Bisect early_initcall(smp_init): runs before khungtaskd, efi_pstore and watchdogs.
  maxcpus=1
  sysctl.kernel.watchdog=1
  sysctl.kernel.hung_task_timeout_secs=45
)

# Concatenate additive cpio overlay with /kexec-init-shim and run it via rdinit
# before original /init. Shim snapshots new kernel's ring buffer to raw disk.
initrd_file="$p/initrd"
shim_used=0
if [[ -n "${KEXEC_TRACE_OVERLAY:-}" ]] && [[ -f "${KEXEC_TRACE_OVERLAY:-}" ]]; then
  if [[ "$kexec_loaded_file" == /sys/kernel/kexec_loaded ]] || [[ "${KEXEC_LOAD_TRACE_TEST:-0}" == 1 ]]; then
    merged_initrd=${KEXEC_LOAD_TRACE_INITRD_OUT:-/run/kexec-initrd-trace.img}
    if cat "$initrd_file" "$KEXEC_TRACE_OVERLAY" > "$merged_initrd" 2> /dev/null; then
      initrd_file="$merged_initrd"
      shim_used=1
      params+=("rdinit=/kexec-init-shim")
      trace_base=${KEXEC_LOAD_TRACE_DEVICE:-${KEXEC_TRACE_DEVICE:-}}
      raw_part=$(readlink -f "$trace_base")
      bname=$(basename "$raw_part")
      sectors=$(cat "/sys/class/block/$bname/size" 2> /dev/null || echo 0)
      if [[ -n "${KEXEC_LOAD_TRACE_SECTORS:-}" ]]; then
        sectors=$KEXEC_LOAD_TRACE_SECTORS
      fi
      if [[ "$sectors" =~ ^[0-9]+$ ]] && [[ "$sectors" -gt 131072 ]]; then
        size_bytes=$((sectors * 512))
        shim_off=$(((size_bytes - 33554432) & ~4095))
        params+=("kexec_trace_dev=$raw_part" "kexec_trace_size=$size_bytes" "kexec_trace_offset=$shim_off")
      fi
    fi
  fi
fi
cmdline=${params[*]}

# Drop any foreign preload before loading so the jump target is deterministic.
if [[ "$(read_loaded)" == 1 ]]; then
  "$kexec_bin" --unload
fi
printf 'kexec-load: loading %s\n' "$p/kernel"
logger -t kexec-load "loading via kexec_load(-c) kernel=$p/kernel initrd=$initrd_file shim=$shim_used" || true
"$kexec_bin" --load "$p/kernel" --initrd="$initrd_file" --append="$cmdline" -c
if [[ "$(read_loaded)" != 1 ]]; then
  printf 'kexec-load: kexec_loaded is still 0 after load\n' >&2
  exit 1
fi

# Raise the current kernel's console_loglevel too: PID1 passes --log-target=kmsg
# to systemd-shutdown, and kernel_kexec prints "Starting new kernel" at KERN_NOTICE
# (level 5), both hidden on the physical screen while printk stays 2 4 1 7.
if [[ -w "$kexec_printk_file" ]]; then
  printf '7 4 1 7\n' > "$kexec_printk_file" || true
fi

# kernel_kexec() calls kmsg_dump(KMSG_DUMP_SHUTDOWN) right before machine_kexec,
# but kmsg_dump_desc filters SHUTDOWN out for pstore unless always_kmsg_dump=Y.
# Enabling it lets efi_pstore write the ring-buffer tail to EFI NVRAM (survives
# reset without NVMe or screen) — even after device_shutdown stops the disks.
if [[ -w "$kexec_kmsg_always_file" ]]; then
  printf 'Y\n' > "$kexec_kmsg_always_file" || true
fi

# Record kmsg past journald death (and past screen-off) to raw swap tail; the
# boot dump unit replays it to journalctl -t kexec-trace on the next boot.
trace_device=${KEXEC_LOAD_TRACE_DEVICE:-${KEXEC_TRACE_DEVICE:-}}
if [[ -n "${KEXEC_TRACE_BIN:-}" ]] && [[ -n "$trace_device" ]]; then
  if [[ "$kexec_loaded_file" == /sys/kernel/kexec_loaded ]] || [[ "${KEXEC_LOAD_TRACE_TEST:-0}" == 1 ]]; then
    "$KEXEC_TRACE_BIN" start "$trace_device" || true
  fi
fi
