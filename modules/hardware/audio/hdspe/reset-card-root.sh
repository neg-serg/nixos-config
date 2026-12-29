set -euo pipefail

# Root-only half of auto-recovery: PCIe reset + rebind via reset-dma.sh's
# --root-step (no sudo, no user units), then mixer and IRQ tuning. PipeWire and
# CamillaDSP belong to the caller (user watchdog or admin shell).
slot=""
for dev in /sys/bus/pci/devices/*; do
  [ -r "$dev/vendor" ] || continue
  if [ "$(cat "$dev/vendor")" = "0x1d18" ] && [ "$(cat "$dev/device")" = "0x3fc6" ]; then
    slot=${dev##*/}
    break
  fi
done
if [ -z "$slot" ]; then
  echo "hdspe-reset-card: no RME 1d18:3fc6 PCI function on the bus" >&2
  exit 2
fi

bash @resetDma@ --root-step "$slot"
systemctl restart hdspe-init-mixer.service
bash @irqTune@
echo "hdspe-reset-card: reset and mixer init done on $slot"
