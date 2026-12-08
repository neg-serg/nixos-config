# Recover the Genelec GLM adapter after its intermittent USB enumeration
# failure (-71): the oneshot is silent while the VID/PID is present; after a
# confirmed absence it power-cycles only the adapter's physical port, falls back
# to an xHCI PM reset after three failed cycles, and backs off for 15 minutes.
# The cadence is seconds, so the timer re-arms on inactivity and keeps no
# Persistent: a 10 s poll has nothing to catch up after boot.
{
  config,
  lib,
  pkgs,
  neg,
  ...
}:
let
  systemData = import ./hardware/system.nix { inherit pkgs config; };
in
(neg.systemdUser lib).mkTimer {
  name = "genlc-usb-recovery";
  description = "Recover the Genelec GLM USB adapter";
  timerDescription = "Check Genelec GLM USB adapter presence";
  script = lib.getExe systemData.genlcUsbRecovery;
  onBootSec = "20s";
  onUnitInactiveSec = "10s";
  accuracySec = "1s";
  networkOnline = false;
  # The timer itself is the retry mechanism; Restart would only race it.
  restart = null;
  # A run is a handful of 2-8 s sleeps; 2m catches a wedged kernel driver
  # instead of blocking the next poll for the default hour.
  timeoutStartSec = "2m";
}
