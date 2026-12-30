set -euo pipefail

# Pin RME HDSPe IRQ off gaming CPUs when userspace-writable, otherwise verify the
# existing mask. With IRQF_NOBALANCING (hardirq_irq=Y) the kernel makes
# /proc/irq/N/smp_affinity* 0444 and returns EPERM on write, so a write with
# `|| true` faked success while IO-APIC kept targeting a gaming CPU.

GAMING_CPUS="@gamingCpus@"
PIN_CPU="@pinCpu@"

# Print CPU indices one per line from a list like "1-3,16".
expand_cpus() {
  local part a b
  local -a parts
  IFS=',' read -r -a parts <<< "$1"
  for part in "${parts[@]}"; do
    if [[ $part == *-* ]]; then
      a=${part%-*}
      b=${part#*-}
      for ((a; a <= b; a++)); do printf '%s\n' "$a"; done
    elif [ -n "$part" ]; then
      printf '%s\n' "$part"
    fi
  done
}

# Return 0 when the two CPU lists share at least one CPU.
cpus_overlap() {
  local c
  local -A seen=()
  for c in $(expand_cpus "$2"); do seen["$c"]=1; done
  for c in $(expand_cpus "$1"); do
    [ -n "${seen[$c]:-}" ] && return 0
  done
  return 1
}

main() {
  local slot="" dev irq="" aff hardirq tid comm_file comm
  local i tuned=0
  for dev in /sys/bus/pci/devices/*; do
    [ -r "$dev/vendor" ] || continue
    if [ "$(cat "$dev/vendor")" = "0x1d18" ] && [ "$(cat "$dev/device")" = "0x3fc6" ]; then
      slot=${dev##*/}
      break
    fi
  done
  [ -n "$slot" ] || return 0

  for ((i = 1; i <= 50; i++)); do
    if [ -s "/sys/bus/pci/devices/$slot/irq" ]; then
      irq=$(cat "/sys/bus/pci/devices/$slot/irq")
      if [ -n "$irq" ] && [ -d "/proc/irq/$irq" ]; then
        break
      fi
    fi
    sleep 0.1
  done
  if [ -z "$irq" ] || [ ! -d "/proc/irq/$irq" ]; then
    echo "hdspe-irq-tune: IRQ of $slot not registered yet" >&2
    return 0
  fi

  aff=$(cat "/proc/irq/$irq/smp_affinity_list")
  # Bash opens redirections left to right: group { ...; } 2>/dev/null to catch
  # the open failure of `>` itself, not just printf's stderr.
  if { printf '%s' "$PIN_CPU" > "/proc/irq/$irq/smp_affinity_list"; } 2> /dev/null; then
    aff=$(cat "/proc/irq/$irq/smp_affinity_list")
    if [ "$aff" != "$PIN_CPU" ] || cpus_overlap "$aff" "$GAMING_CPUS"; then
      echo "hdspe-irq-tune: IRQ $irq affinity write kept $aff instead of $PIN_CPU" >&2
      return 1
    fi
    echo "hdspe-irq-tune: IRQ $irq pinned to CPU $PIN_CPU (smp_affinity_list=$aff)"
  elif cpus_overlap "$aff" "$GAMING_CPUS"; then
    echo "hdspe-irq-tune: IRQ $irq affinity $aff overlaps gaming CPUs $GAMING_CPUS and is read-only (IRQF_NOBALANCING; boot irqaffinity= required)" >&2
    return 1
  else
    echo "hdspe-irq-tune: IRQ $irq read-only affinity $aff clear of gaming CPUs $GAMING_CPUS (IRQF_NOBALANCING)"
  fi

  # Only non-hardirq builds create irq/$irq-* threads to lift to FIFO 90; skip the
  # full /proc scan in hardirq mode.
  hardirq=$(cat /sys/module/snd_hdspe/parameters/hardirq_irq 2> /dev/null || true)
  if [ "$hardirq" != "Y" ]; then
    for comm_file in /proc/[0-9]*/comm; do
      comm=$(cat "$comm_file" 2> /dev/null || true)
      case $comm in
        "irq/$irq-"*)
          tid=${comm_file#/proc/}
          tid=${tid%/comm}
          if chrt --pid --fifo 90 "$tid" > /dev/null 2>&1; then
            tuned=$((tuned + 1))
          fi
          ;;
      esac
    done
  fi
  if [ "$tuned" -gt 0 ]; then
    echo "hdspe-irq-tune: lifted $tuned IRQ thread(s) of IRQ $irq to FIFO 90"
  fi
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
