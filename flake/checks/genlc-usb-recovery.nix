{
  pkgs,
  lib,
  nixpkgs,
  inputs,
  self,
  mkOkCheck,
  mkScriptCheck,
  mkStubArgs,
  textCheckSource,
}:
# A failed disable write must still be followed by a re-enable. This is the
# ENODEV path taken when the xHCI controller dies while the GLM adapter is
# connected; exiting between the writes leaves usb5-port1 disabled forever.

let
  recovery =
    (import ../../hosts/trantor/hardware/system.nix {
      inherit pkgs;
      # Only genlcUsbRecovery is evaluated; it does not consume host config.
      config = { };
    }).genlcUsbRecovery;
in
mkScriptCheck "genlc-usb-recovery" [ ] ''
  sysfs="$TMPDIR/sys"
  port="$sysfs/bus/pci/devices/0000:7c:00.4/usb5/5-0:1.0/usb5-port1"
  mkdir -p "$port" "$sysfs/bus/usb/devices"
  printf '0002\n' > "$sysfs/bus/pci/devices/0000:7c:00.4/usb5/idProduct"
  ln -s /dev/full "$port/disable"

  # Fail the disable write, then restore a writable port and the adapter
  # during the two-second power-off delay. The fixed helper writes 0 and
  # discovers the adapter; the old helper exits before either can happen.
  (
    sleep 6
    rm "$port/disable"
    printf '1\n' > "$port/disable"
    adapter="$sysfs/bus/usb/devices/5-1"
    mkdir -p "$adapter"
    printf '1781\n' > "$adapter/idVendor"
    printf '0e39\n' > "$adapter/idProduct"
  ) &
  fixture_pid=$!

  set +e
  GENLC_USB_SYSFS_ROOT="$sysfs" \
    GENLC_USB_RETRY_FILE="$TMPDIR/retry-after" \
    ${recovery}/bin/genlc-usb-recovery
  recovery_status=$?
  set -e
  wait "$fixture_pid"

  [ "$recovery_status" -eq 0 ]
  [ "$(<"$port/disable")" = 0 ]

  # If the controller also rejects the re-enable write, port recovery cannot
  # succeed. The helper must reset only this PCI function through PM, rebind
  # xhci_hcd, and discover the adapter instead of exiting into a tight loop.
  xhci_sysfs="$TMPDIR/xhci-sys"
  xhci_controller="$xhci_sysfs/bus/pci/devices/0000:7c:00.4"
  xhci_port="$xhci_controller/usb5/5-0:1.0/usb5-port1"
  xhci_driver="$xhci_sysfs/bus/pci/drivers/xhci_hcd"
  mkdir -p "$xhci_port" "$xhci_sysfs/bus/usb/devices" "$xhci_driver"
  printf '0002\n' > "$xhci_controller/usb5/idProduct"
  printf 'bus\n' > "$xhci_controller/reset_method"
  printf '%s' "" > "$xhci_controller/reset"
  printf '%s' "" > "$xhci_driver/unbind"
  printf '%s' "" > "$xhci_driver/bind"
  ln -s /dev/full "$xhci_port/disable"

  (
    while [ ! -s "$xhci_controller/reset" ]; do
      sleep 0.1
    done
    adapter="$xhci_sysfs/bus/usb/devices/5-1"
    mkdir -p "$adapter"
    printf '1781\n' > "$adapter/idVendor"
    printf '0e39\n' > "$adapter/idProduct"
  ) &
  reset_fixture_pid=$!

  set +e
  GENLC_USB_SYSFS_ROOT="$xhci_sysfs" \
    GENLC_USB_RETRY_FILE="$TMPDIR/xhci-retry-after" \
    ${recovery}/bin/genlc-usb-recovery
  reset_status=$?
  set -e
  if kill -0 "$reset_fixture_pid" 2>/dev/null; then
    kill "$reset_fixture_pid"
  fi
  wait "$reset_fixture_pid" 2>/dev/null || true

  [ "$reset_status" -eq 0 ]
  [ "$(<"$xhci_controller/reset_method")" = pm ]
  [ "$(<"$xhci_controller/reset")" = 1 ]
  [ "$(<"$xhci_driver/unbind")" = 0000:7c:00.4 ]
  [ "$(<"$xhci_driver/bind")" = 0000:7c:00.4 ]
''
