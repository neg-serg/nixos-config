##
# Module: user/nix-maid/sys/user-services/shairport-sync
# Purpose: AirPlay 1 (RAOP) receiver as a systemd *user* unit, so the decoded
# stream lands in the session PipeWire graph.
##

# Why not services.shairport-sync: the nixpkgs module runs the daemon as the
# system user `shairport` (uid 989) with no XDG_RUNTIME_DIR, so the PipeWire
# backend resolves to /run/user/989/pipewire-0 — a socket that does not exist
# while the graph listens on /run/user/1000. Sessions decode, nothing reaches
# the journal at verbosity 1, and no client shows in `pw-dump` (2026-11-24). As
# the main user the unit inherits XDG_RUNTIME_DIR plus the user units.

# The nixpkgs build has the PipeWire backend compiled in (version string carries
# "-PipeWire-"); nixpkgs' AirPlay 2 option stays off, so this is classic RAOP.
# Firewall ports are host policy, not openFirewall: tcp/5000 and udp/6001-6011
# are opened on net1 in hosts/trantor/services/policy.nix.
{
  lib,
  pkgs,
  config,
  ...
}:
let
  # Module-shaped systemd user units (lib/systemd-user.nix)
  systemdUser = config.lib.neg.systemdUser;
  hasPassword = config.lib.neg.pathExists "secrets/home/shairport-password.sops.yaml";
  passwordPath =
    if hasPassword then config.sops.secrets."shairport-password".path else "/nonexistent";

  # libconfig file (same syntax the nixpkgs module generates); the name is what
  # iPhone/Mac/iTunes show in the AirPlay picker.

  # `pipewire.sink_target` pins AirPlay to the monitors' DSP input, so it keeps
  # playing on the RME AES pair whichever output `pwout` selects for the desktop.
  # `game-stereo`, not the RME hardware node: targeting the sink bypassed
  # CamillaDSP room correction and ran the stream through pwroute's AUX loop
  # (audibly worse, 2026-11-24). modules/hardware/audio/dsp/route.sh starts the
  # insert for any app playing there, and camilladsp-playback stays on AES.

  configFile = pkgs.writeText "shairport-sync.conf" ''
    general = {
      name = "Trantor AirPlay";
      output_backend = "pipewire";
      ${lib.optionalString hasPassword ''password = "@SHAIRPORT_PASSWORD@";''}
    };
    pipewire = {
      sink_target = "game-stereo";
    };
    diagnostics = {
      log_verbosity = 1;
    };
  '';
  # Render the config under XDG_RUNTIME_DIR at launch and substitute the SOPS
  # password, so the plaintext never reaches the store.
  startScript = pkgs.writeShellScript "shairport-sync-start" ''
    set -euo pipefail
    cfg="''${XDG_RUNTIME_DIR:-/run/user/1000}/shairport-sync.conf"
    ${pkgs.coreutils}/bin/install -m 600 ${configFile} "$cfg"
    ${lib.optionalString hasPassword ''
      ${pkgs.replace-secret}/bin/replace-secret '@SHAIRPORT_PASSWORD@' ${lib.escapeShellArg passwordPath} "$cfg"
    ''}
    exec ${lib.getExe pkgs.shairport-sync} -c "$cfg"
  '';
in
{
  sops.secrets."shairport-password" = lib.mkIf hasPassword {
    sopsFile = config.lib.neg.path "secrets/home/shairport-password.sops.yaml";
    format = "yaml";
    key = "password";
    owner = config.lib.neg.mainUser;
    mode = "0400";
  };

  systemd.user.services.shairport-sync = systemdUser.mkUserService {
    presets = [
      "defaultWanted"
      "audioGraph"
      "restartOnFailure"
    ];
    description = "shairport-sync AirPlay receiver (user PipeWire output)";
    # The preset only carries After=; pull the audio units in as well so a
    # session that starts without PipeWire still brings the receiver up.
    wants = [
      "pipewire.service"
      "wireplumber.service"
    ];
    serviceConfig = {
      ExecStart = "${startScript}";
      RestartSec = "3s";
    };
  };
}
