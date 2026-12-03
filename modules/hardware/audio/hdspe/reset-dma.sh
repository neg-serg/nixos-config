#!/usr/bin/env bash
# Recover the RME HDSPe from a stuck playback DMA.
#
# Symptom: the card reports `state: RUNNING` while `hw_ptr` and the interrupt
# counter stay frozen, CamillaDSP starves ("waited 1s but only got 0 of 4096
# bytes, skipping chunk") and the monitors are silent even though PipeWire is
# writing the AES ports — measurable on `alsa_output…:monitor_AUX*` while a
# tone plays. A warm reboot may not clear it; only a PCIe function reset does.
#
# Order matters twice: no client may hold the device across the reset, and the
# mixer init has to follow it, because the driver zeroes the hardware mixer on
# load (a rebind alone leaves the AES pair silent).
#
# This is the tool for a machine that is already broken, so it has to survive
# its own failures:
#
#   * the function is found by PCI ID (1d18:3fc6), not under the driver
#     directory. A rejected rebind leaves the card present but unbound, and
#     looking under the driver made that state — the one this script exists to
#     repair — the one it refused to touch ("no card is bound to snd_hdspe")
#     while the graph was down;
#   * sudo is authorised before anything is stopped, so a cancelled password
#     prompt no longer costs the machine its sound;
#   * an EXIT trap starts the graph again on every path, including a failed
#     reset and Ctrl-C;
#   * the privileged part is this file re-executed as root (`--root-step
#     <slot>`): every sysfs write is checked, the bind is retried, and driver
#     reload / function re-enumeration fallbacks run before giving up;
#   * success means the driver is bound, the ALSA card is back and the mixer is
#     at unity — not that the last `systemctl` call returned 0.
#
# Exit status: 0 recovered; 1 the card is back but the reset did not complete
# (the DMA may still be stuck, a power cycle is the remaining fix); 2 nothing
# to recover or the card did not come back. The graph is restored in all three
# cases.
#
# Run as the user, not as root: the graph units are `--user`, and only the PCIe
# and system-unit steps escalate.
set -euo pipefail

PCI_VENDOR=0x1d18 # RME
PCI_DEVICE=0x3fc6 # HDSPe AIO Pro
DRIVER=snd_hdspe

# Stopped before the reset. camilladsp-route belongs here: it starts the daemon
# back up as soon as it sees the unit inactive and the sink in use, which would
# put a client on the card in the middle of the reset.
USER_STOP=(
  camilladsp-route.service
  camilladsp.service
  pipewire.socket
  pipewire-pulse.socket
  pipewire.service
  pipewire-pulse.service
  wireplumber.service
)
# camilladsp-route comes last: it starts the clients it needs (audioGraph).
USER_START=(
  pipewire.socket
  pipewire-pulse.socket
  wireplumber.service
  pipewire.service
  pipewire-pulse.service
  camilladsp-route.service
)

GRAPH_STOPPED=0
DSP_WAS_ACTIVE=no

log() { printf 'hdspe-reset: %s\n' "$*"; }
warn() { printf 'hdspe-reset: %s\n' "$*" >&2; }
die() {
  printf 'hdspe-reset: %s\n' "$*" >&2
  exit 2
}

# The card keeps its PCI address across a reset, but not its binding: find it
# by vendor/device so an unbound function (the state a failed reset leaves) is
# still found.
find_slot() {
  local dev
  for dev in /sys/bus/pci/devices/*; do
    [ -d "$dev" ] || continue
    if [ "$(cat "$dev/vendor" 2> /dev/null)" = "$PCI_VENDOR" ] \
      && [ "$(cat "$dev/device" 2> /dev/null)" = "$PCI_DEVICE" ]; then
      printf '%s\n' "${dev##*/}"
      return 0
    fi
  done
  return 1
}

is_bound() {
  local driver
  driver=$(readlink -f "/sys/bus/pci/devices/$1/driver" 2> /dev/null || true)
  [ "${driver##*/}" = "$DRIVER" ]
}

# The ALSA index does not survive a rebind, so read it instead of assuming
# card0 (the dropped tone probe did assume it).
card_index() {
  local i idx
  for ((i = 0; i < 30; i++)); do
    idx=$(awk 'tolower($0) ~ /hdspe/ { print $1; exit }' /proc/asound/cards 2> /dev/null || true)
    if [ -n "$idx" ]; then
      printf '%s\n' "$idx"
      return 0
    fi
    sleep 0.1
  done
  return 1
}

stop_graph() {
  log "stopping the pipewire graph"
  # An inactive unit is not an error; a real stop failure is reported and
  # ignored: the reset still has to run, and the trap starts the graph again.
  systemctl --user stop "${USER_STOP[@]}" || warn "some units did not stop; continuing"
}

start_graph() {
  log "starting the pipewire graph"
  systemctl --user reset-failed "${USER_START[@]}" 2> /dev/null || true
  systemctl --user start "${USER_START[@]}" || return 1
  # The router owns the daemon (it starts it while the speaker output is in
  # use); this only puts back one that was running before the reset.
  if [ "$DSP_WAS_ACTIVE" = yes ]; then
    systemctl --user start camilladsp.service || warn "camilladsp did not start; its router retries"
  fi
  systemctl --user is-active --quiet pipewire.service wireplumber.service
}

on_exit() {
  local rc=$?
  trap - EXIT
  if [ "$GRAPH_STOPPED" = 1 ]; then
    GRAPH_STOPPED=0
    start_graph || warn "the graph is not up: systemctl --user status pipewire wireplumber"
  fi
  exit "$rc"
}

# The privileged half. Re-executed from this file as root so one sudo prompt
# covers the whole sequence and a failure can be reported (and retried) inside
# it, instead of dying between two separate sudo calls.
#
# Returns 0 when the function is bound and the reset ran, 3 when it is bound
# but the reset write failed, 4 when it is not bound (or the input is unusable).
# The codes are distinct from sudo's own 1 so a failed escalation cannot be
# mistaken for a recovered card.
root_step() {
  local slot=${1:-} dev drv method attempt i bound=0 reset_ok=1 new_slot

  case $slot in
    [0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f].[0-7]) ;;
    *)
      printf 'hdspe-reset[root]: bad PCI slot %q\n' "$slot" >&2
      return 4
      ;;
  esac

  if [ "$(id -u)" -ne 0 ]; then
    printf 'hdspe-reset[root]: this half must run as root\n' >&2
    return 4
  fi

  # sudo may hand us a minimal secure_path; every tool this half calls (cat,
  # readlink, sleep, modprobe, dmesg, tail) lives in the system profile.
  export PATH="/run/current-system/sw/bin:/run/wrappers/bin:$PATH"

  dev="/sys/bus/pci/devices/$slot"
  drv="/sys/bus/pci/drivers/$DRIVER"

  rlog() { printf 'hdspe-reset[root]: %s\n' "$*"; }
  rerr() { printf 'hdspe-reset[root]: %s\n' "$*" >&2; }

  # Write one sysfs attribute and print the kernel's own error message: a bare
  # `echo > bind` leaves the reason buried in a multi-line sh -c.
  attr_write() { # path, value, label
    local out
    if out=$({ printf '%s' "$2" > "$1"; } 2>&1); then
      rlog "$3: ok"
    else
      rerr "$3: FAILED: ${out:-no message}"
      return 1
    fi
  }

  present() { [ -d "$dev" ] && [ "$(cat "$dev/vendor" 2> /dev/null)" = "$PCI_VENDOR" ]; }

  wait_ready() {
    local n
    for ((n = 0; n < 50; n++)); do
      present && return 0
      sleep 0.1
    done
    return 1
  }

  if [ ! -d "$dev" ]; then
    rerr "$slot is not on the PCI bus"
    return 4
  fi

  if [ ! -d "$drv" ]; then
    rlog "driver $DRIVER is not loaded; loading it"
    if ! modprobe "$DRIVER"; then
      rerr "modprobe $DRIVER failed"
      return 4
    fi
    sleep 1
  fi
  if [ ! -d "$drv" ]; then
    rerr "driver $DRIVER is not registered"
    return 4
  fi

  method=$(cat "$dev/reset_method" 2> /dev/null || true)
  rlog "$slot: reset methods: ${method:-unknown}"

  # 1. The driver's remove has to run before the reset, or it keeps state
  #    (PCM, IRQ, mixer) that no longer matches the hardware.
  if is_bound "$slot"; then
    rlog "unbinding $slot from $DRIVER"
    attr_write "$drv/unbind" "$slot" "unbind" || return 4
  else
    rlog "$slot is already unbound (left that way by an earlier reset)"
  fi

  # 2. Function reset. The kernel saves and restores the config space around
  #    it; with no FLR/PM method, "bus" is a secondary bus reset of the root
  #    port, which is what clears the stuck DMA. A failure here does not abort:
  #    the device is unbound and must be bound again either way.
  if ! attr_write "$dev/reset" 1 "reset"; then
    reset_ok=0
  fi
  wait_ready || rerr "the function does not answer config space after the reset"

  # 3. Bind. The write's exit status is not the whole answer: a deferred probe
  #    returns success with no driver attached, so the driver symlink is the
  #    check. A second reset between attempts is cheap and has cleared a card
  #    that came back half awake.
  for ((attempt = 1; attempt <= 3; attempt++)); do
    if is_bound "$slot"; then
      bound=1
      break
    fi
    if [ "$attempt" -gt 1 ]; then
      rlog "attempt $attempt: reset again, then bind"
      if attr_write "$dev/reset" 1 "reset"; then
        reset_ok=1
      fi
      wait_ready || true
    fi
    if ! attr_write "$drv/bind" "$slot" "bind (attempt $attempt)"; then
      sleep 1
      continue
    fi
    if is_bound "$slot"; then
      bound=1
      break
    fi
    rerr "bind returned success but no driver is attached (deferred probe)"
    sleep 1
  done

  # 4. Fallbacks. Reloading the driver probes the function from scratch;
  #    removing and rescanning rebuilds the pci_dev, which is the only way to
  #    clear stale IRQ/ACPI state without a reboot.
  if [ "$bound" -eq 0 ]; then
    rlog "reloading $DRIVER"
    modprobe -r "$DRIVER" 2> /dev/null || true
    modprobe "$DRIVER" 2> /dev/null || true
    for ((i = 0; i < 50; i++)); do
      if is_bound "$slot"; then
        bound=1
        break
      fi
      sleep 0.1
    done
  fi

  if [ "$bound" -eq 0 ]; then
    rlog "removing the function and rescanning the bus"
    printf '%s' 1 > "$dev/remove" 2> /dev/null || true
    sleep 1
    printf '%s' 1 > /sys/bus/pci/rescan 2> /dev/null || true
    for ((i = 0; i < 50; i++)); do
      new_slot=$(find_slot || true)
      if [ -n "$new_slot" ] && [ "$new_slot" != "$slot" ]; then
        rlog "the function came back as $new_slot"
        slot=$new_slot
        dev="/sys/bus/pci/devices/$slot"
      fi
      if is_bound "$slot"; then
        bound=1
        break
      fi
      sleep 0.1
    done
  fi

  if [ "$bound" -ne 1 ]; then
    rerr "giving up: $slot is not bound to $DRIVER"
    rerr "last kernel messages:"
    dmesg 2> /dev/null | tail -n 20 >&2 || true
    return 4
  fi

  rlog "$slot is bound to $DRIVER"
  if [ "$reset_ok" -ne 1 ]; then
    rerr "the reset write failed; the DMA may still be stuck"
    return 3
  fi
  return 0
}

main() {
  local slot card rc=0 self bash_bin systemctl_bin i mixer_value

  if [ "$(id -u)" -eq 0 ]; then
    die "run as the user, not root: the graph units are --user (just hdspe-reset)"
  fi

  bash_bin=$(command -v bash)
  systemctl_bin=$(command -v systemctl)
  self=$(readlink -f "$0")

  if ! slot=$(find_slot); then
    log "no RME HDSPe ($PCI_VENDOR:$PCI_DEVICE) on the bus; rescanning PCI"
    sudo -v || die "sudo failed; nothing was changed"
    sudo "$bash_bin" -c 'printf 1 > /sys/bus/pci/rescan' || die "PCI rescan failed; nothing was changed"
    sleep 1
    slot=$(find_slot) || die "no RME HDSPe on the PCI bus (lspci -d 1d18:); check the card or power-cycle"
  fi

  if is_bound "$slot"; then
    log "card at PCI $slot, bound to $DRIVER"
  else
    log "card at PCI $slot, unbound (an earlier reset left it that way); this run rebinds it"
  fi

  # Authorise sudo before anything is stopped: a cancelled prompt must not cost
  # the machine its sound. A policy that does not cache the ticket makes the
  # root step prompt again; the EXIT trap is what keeps that survivable.
  log "authorising sudo (may prompt now, before the graph is stopped)"
  sudo -v || die "sudo failed; nothing was changed"
  sudo -n -v 2> /dev/null || warn "sudo does not cache the ticket; the root step may prompt again"

  if systemctl --user is-active --quiet camilladsp.service 2> /dev/null; then
    DSP_WAS_ACTIVE=yes
  fi

  GRAPH_STOPPED=1
  trap on_exit EXIT
  stop_graph

  log "resetting the PCIe function"
  sudo "$bash_bin" "$self" --root-step "$slot" || rc=$?
  case $rc in
    0) ;;
    3)
      warn "the card is bound again but the reset write failed: the DMA may still be stuck"
      rc=1
      ;;
    *) die "the PCIe root step failed (exit $rc); see the messages above" ;;
  esac

  card=$(card_index) || die "the driver is bound but no HDSPe ALSA card appeared"
  # /proc/asound/cards appears when the card registers; /dev/snd/controlC* is
  # created by udev a moment later, and amixer addresses the card through it.
  # A reset lands exactly in that window, so wait for the node before the mixer
  # runs — otherwise amixer says "Invalid card number" and the mixer stays at
  # whatever the driver left behind.
  for ((i = 0; i < 50; i++)); do
    if [ -e "/dev/snd/controlC$card" ]; then
      break
    fi
    sleep 0.1
  done
  log "ALSA card $card is back"

  # The driver zeroes the hardware mixer on load; without this the graph runs
  # and the AES pair stays silent.
  log "re-initialising the hardware mixer"
  sudo "$systemctl_bin" restart hdspe-init-mixer.service || {
    warn "hdspe-init-mixer.service failed"
    rc=1
  }

  # The controls are MIXER name 'Chn', index N — `cget "Chn 3"` and
  # `cget "Chn,3"` are both wrong (control vs simple-control syntax); only the
  # sget/sset comma form reads and writes them.
  if command -v amixer > /dev/null 2>&1; then
    mixer_value=$(amixer -c "$card" sget "Chn,3" 2> /dev/null || true)
    if [[ $mixer_value == *"100%"* ]]; then
      log "mixer verified: Chn,3 is at unity"
    else
      warn "the mixer is not at unity; run: sudo systemctl restart hdspe-init-mixer"
      rc=1
    fi
  fi

  GRAPH_STOPPED=0
  if ! start_graph; then
    warn "the graph did not start; check systemctl --user status pipewire wireplumber"
    rc=1
  fi

  if [ "$rc" -eq 0 ]; then
    log "OK: card $card is back, the mixer is at unity and the graph is running"
  else
    warn "the card is back but the reset did not complete"
  fi
  return "$rc"
}

if [ "${1:-}" = "--root-step" ]; then
  shift
  root_step "$@"
  exit
fi

main "$@"
