##
# Module: media/audio/mpd-voice
# Purpose: install the MPD voice client (mpd-voice) and its system-wide config.
# Key options: features.media.audio.mpdVoice.{enable,language,wakeWord,stt,tts}
# Dependencies: pkgs.neg.mpd-voice (rust-pkgs/mpd-voice), speech
#               recognition from features.media.audio.speech (STT :8002); no
#               TTS on this host.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.features.media.audio.mpdVoice;
  enabled = config.lib.neg.enabled "media.audio.mpdVoice";
  passwordFile =
    if
      config.lib.neg.pathExists "secrets/home/mpd-password.sops.yaml"
      && config.sops.secrets ? "mpd-password"
    then
      config.sops.secrets."mpd-password".path
    else
      "/nonexistent";
  # mpd-voice defaults to port 6600; point it at aurora-daemon on 6601 and read
  # the token from sops at launch so plaintext never lands in the store TOML.
  mpdVoice = pkgs.writeShellScriptBin "mpd-voice" ''
    if [ -r ${lib.escapeShellArg passwordFile} ]; then
      export MPD_PASSWORD="$(${pkgs.coreutils}/bin/cat ${lib.escapeShellArg passwordFile})"
    fi
    exec ${lib.getExe pkgs.neg.mpd-voice} "$@"
  '';

  # Only the settings the client understands; the file is a starting point —
  # ~/.config/mpd-voice/config.toml overrides it key by key.
  settings = lib.filterAttrs (_: value: value != "") {
    mpd_host = "127.0.0.1";
    mpd_port = 6601;
    language = cfg.language;
    wake_word = cfg.wakeWord;
    stt = cfg.stt;
    stt_url = cfg.sttUrl;
    tts = cfg.tts;
    tts_url = cfg.ttsUrl;
  };
  # lib.generators.toJSON quotes strings, which is exactly TOML's basic string
  # syntax for the simple values used here.
  tomlLine = key: value: "${key} = ${lib.generators.toJSON { } value}";
  configText =
    lib.concatStringsSep "\n" ([ "[mpd-voice]" ] ++ lib.mapAttrsToList tomlLine settings) + "\n";
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      mpdVoice # voice control for aurora-daemon: local STT -> MPD commands with sops password
    ];

    # XDG default; the user file (~/.config/mpd-voice/config.toml) wins. The
    # CLI takes the same values as flags, so this is convenience, not a gate.
    environment.etc."xdg/mpd-voice/config.toml".text = configText;
  };
}
