shopt -s nullglob

# Test-only overrides; the system unit uses the real sysfs and /run.
sysfs_root=${GENLC_USB_SYSFS_ROOT:-/sys}
retry_file=${GENLC_USB_RETRY_FILE:-/run/genlc-usb-recovery-retry-after}

adapter_present() {
  local device
  for device in "$sysfs_root"/bus/usb/devices/*; do
    [[ -r "$device/idVendor" && -r "$device/idProduct" ]] || continue
    [[ $(< "$device/idVendor") == "1781" && $(< "$device/idProduct") == "0e39" ]] && return 0
  done
  return 1
}

if adapter_present; then
  rm -f "$retry_file"
  exit 0
fi

echo "genlc-usb-recovery: GLM adapter is absent; confirming before a port power cycle"
sleep 5
if adapter_present; then
  rm -f "$retry_file"
  echo "genlc-usb-recovery: GLM adapter returned without intervention"
  exit 0
fi

now=$(date +%s)
retry_after=0
if [[ -r "$retry_file" ]]; then
  read -r retry_after < "$retry_file" || retry_after=0
fi
[[ $retry_after =~ ^[0-9]+$ ]] || retry_after=0
if ((now < retry_after)); then
  exit 0
fi

# The adapter is on port 1 of the USB 2.0 root hub behind this xHCI
# controller (5-1 in the current boot). Discover the root hub by its PCI
# address and idProduct instead of assuming that its bus number stays 5.
# Port 2 carries the wireless receiver and is deliberately untouched.
ports=()
for hub in "$sysfs_root"/bus/pci/devices/0000:7c:00.4/usb*; do
  [[ -r "$hub/idProduct" ]] || continue
  [[ $(< "$hub/idProduct") == "0002" ]] || continue
  hub_name=${hub##*/}
  bus_number=${hub_name#usb}
  candidate="$hub/$bus_number-0:1.0/$hub_name-port1"
  [[ -d "$candidate" ]] && ports+=("$candidate")
done
if ((${#ports[@]} != 1)); then
  echo "genlc-usb-recovery: expected one GLM USB 2.0 port, found ${#ports[@]}" >&2
  exit 1
fi
disable="${ports[0]}/disable"
if [[ ! -w "$disable" ]]; then
  echo "genlc-usb-recovery: $disable is not writable" >&2
  exit 1
fi

controller="$sysfs_root/bus/pci/devices/0000:7c:00.4"
controller_name=${controller##*/}
driver="$sysfs_root/bus/pci/drivers/xhci_hcd"

backoff() {
  printf '%s\n' "$(($(date +%s) + 900))" > "$retry_file"
  echo "genlc-usb-recovery: $1; backing off for 15 minutes" >&2
  exit 1
}

reset_controller() {
  if [[ ! -w "$controller/reset" || ! -w "$controller/reset_method" || ! -w "$driver/unbind" || ! -w "$driver/bind" ]]; then
    echo "genlc-usb-recovery: xHCI reset controls are unavailable" >&2
    return 1
  fi

  echo "genlc-usb-recovery: resetting $controller_name after port I/O failed"
  if ! printf '%s\n' "$controller_name" > "$driver/unbind"; then
    echo "genlc-usb-recovery: failed to unbind the xHCI controller" >&2
    return 1
  fi

  # This function offers PM reset only. Pin that method so a future kernel
  # cannot silently widen this recovery to a bus reset affecting siblings.
  if ! printf 'pm\n' > "$controller/reset_method" || ! printf '1\n' > "$controller/reset"; then
    echo "genlc-usb-recovery: failed to reset the xHCI controller" >&2
    printf '%s\n' "$controller_name" > "$driver/bind" 2> /dev/null || true
    return 1
  fi
  if ! printf '%s\n' "$controller_name" > "$driver/bind"; then
    echo "genlc-usb-recovery: failed to rebind the xHCI controller" >&2
    return 1
  fi

  sleep 8
  adapter_present
}

for attempt in 1 2 3; do
  echo "genlc-usb-recovery: power-cycling ${ports[0]} (attempt $attempt/3)"
  # A dead xHCI controller can reject the disable write with ENODEV after
  # the kernel has already marked the port disabled. Never exit on that
  # error before writing 0: doing so keeps the adapter off after the
  # controller recovers and every later timer run repeats the same failure.
  disable_status=0
  printf '1\n' > "$disable" || disable_status=$?
  sleep 2
  if ! printf '0\n' > "$disable"; then
    echo "genlc-usb-recovery: failed to re-enable the GLM port" >&2
    if reset_controller; then
      rm -f "$retry_file"
      echo "genlc-usb-recovery: GLM adapter is back after the xHCI reset"
      exit 0
    fi
    backoff "xHCI reset did not restore the adapter"
  fi
  if ((disable_status != 0)); then
    echo "genlc-usb-recovery: disable write failed; port re-enabled, retrying discovery" >&2
  fi
  sleep 8
  if adapter_present; then
    rm -f "$retry_file"
    echo "genlc-usb-recovery: GLM adapter is back"
    exit 0
  fi
done

backoff "adapter is still absent"
