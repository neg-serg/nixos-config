shopt -s nullglob

# The netdev appears a few lines before the debugfs dirs do: mt7925_init()
# calls mt76_register_device() first and mt7925_init_debugfs() after it.
for _ in {1..50}; do
  dirs=(/sys/kernel/debug/ieee80211/phy*/mt76)
  [ "${#dirs[@]}" -gt 0 ] && break
  sleep 0.2
done

if [ "${#dirs[@]}" -eq 0 ]; then
  # No phy at all is a card that probe has not reached yet, and the device
  # unit retries then; a phy without mt76 means the driver bound but its
  # debugfs never appeared — that is worth a failed unit.
  phys=(/sys/class/ieee80211/phy*)
  if [ "${#phys[@]}" -gt 0 ]; then
    echo "mt7925-disable-pm: phy exists but no mt76 debugfs dir" >&2
    exit 1
  fi
  echo "mt7925-disable-pm: no mt7925e phy yet, nothing to pin" >&2
  exit 0
fi

for dir in "${dirs[@]}"; do
  echo 0 > "$dir/deep-sleep"
  echo 0 > "$dir/runtime-pm"
  echo "mt7925-disable-pm: $dir runtime-pm=$(cat "$dir/runtime-pm") deep-sleep=$(cat "$dir/deep-sleep")"
done
