set -euo pipefail

# Keep snd_hdspe's threaded IRQ above userspace RT audio threads (PipeWire FIFO
# 20, CamillaDSP FIFO 19) on one thread-0 CPU. With `threadirqs` on a level IO-APIC
# pin, a starved IRQ thread leaves the pin masked until the thread runs.
slot=""
for dev in /sys/bus/pci/devices/*; do
  [ -r "$dev/vendor" ] || continue
  if [ "$(cat "$dev/vendor")" = "0x1d18" ] && [ "$(cat "$dev/device")" = "0x3fc6" ]; then
    slot=${dev##*/}
    break
  fi
done
if [ -z "$slot" ]; then
  exit 0
fi

irq=""
for _ in $(seq 1 50); do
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
  exit 0
fi

# CPU 12 is thread 0 of core 12 (siblings 12,28), inside default_smp_affinity and
# off the GPU IRQ thread's CPU 21/22 neighbourhood.
if [ -d /sys/devices/system/cpu/cpu12 ]; then
  printf '%s' 12 > "/proc/irq/$irq/smp_affinity_list" 2> /dev/null || true
fi

tuned=0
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
echo "hdspe-irq-tune: IRQ $irq, affinity $(cat /proc/irq/$irq/smp_affinity_list), threads tuned $tuned"
