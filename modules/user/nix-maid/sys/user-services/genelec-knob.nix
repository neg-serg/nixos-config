##
# Module: user/nix-maid/sys/user-services/genelec-knob
# Purpose: bridge the ROG SPEEDNOVA keyboard roller's vendor HID reports to
# the Genelec SAM volume path (`Genelec.turn ±1` / `genlc volume --by`).
##
# The roller never sends the standard Consumer Page volume usages the receiver
# advertises, so Hyprland's XF86Audio* binds cannot see it. The bridge reads the
# consumer-control hidraw node and forwards each 0x04 0x72 0x01/0x04 detent.
{
  pkgs,
  lib,
  config,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;

  bridge = pkgs.writeShellApplication {
    name = "rog-knob-genelec";
    runtimeInputs = [
      pkgs.python3 # hidraw event loop and vendor report decoding
    ];
    text = ''
      exec python3 ${./scripts/rog-knob-genelec.py} \
        ${lib.getExe pkgs.pleamar} \
        ${lib.getExe pkgs.neg.genlc} \
        ${lib.getExe' pkgs.coreutils "timeout"}
    '';
  };
in
lib.mkIf (config.lib.neg.enabled "gui") {
  systemd.user.services.genelec-knob = systemdUser.mkUserService {
    presets = [
      "defaultWanted"
      "restartOnFailure"
    ];
    description = "ROG keyboard roller -> Genelec SAM volume";
    serviceConfig = {
      ExecStart = lib.getExe bridge;
      RestartSec = 3;
    };
  };
}
