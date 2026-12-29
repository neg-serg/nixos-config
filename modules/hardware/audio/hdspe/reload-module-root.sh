set -euo pipefail

# Live swap of the signed snd-hdspe .ko after agent-switch without reboot.
# The caller stops the user audio graph first. rmmod failing (busy) aborts
# before anything is unloaded, so the caller's graph restart recovers as-is.
[ "$(id -u)" -eq 0 ] || exit 1
new_ko=@newKo@
prev_ko=@prevKo@
[ -f "$new_ko" ] || {
  echo "hdspe-module-reload: missing $new_ko" >&2
  exit 2
}

if ! rmmod snd_hdspe; then
  echo "hdspe-module-reload: rmmod refused (module busy); nothing unloaded" >&2
  exit 1
fi
if ! insmod "$new_ko"; then
  echo "hdspe-module-reload: patched insmod failed; restoring previous module" >&2
  if [ -f "$prev_ko" ]; then
    insmod "$prev_ko" || echo "hdspe-module-reload: fallback insmod failed" >&2
  fi
  exit 1
fi

systemctl restart hdspe-init-mixer.service
systemctl start hdspe-irq-tune.service
echo "hdspe-module-reload: hardirq_irq=$(cat /sys/module/snd_hdspe/parameters/hardirq_irq 2> /dev/null || echo missing)"
