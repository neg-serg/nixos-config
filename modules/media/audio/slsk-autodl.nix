##
# Module: media/audio/slsk-autodl
# Purpose: Soulseek auto-download bridge for Aurora playlist additions and VK DM imports.
#   aurora-daemon notifies the bridge over a Unix datagram socket on playlistadd of service
#   tracks; the bridge drives Soulseek through the aurora_slsk plugin inside Nicotine+,
#   moves finished downloads into <music>/Soulseek/autodl, refreshes the library index and
#   swaps playlist stream URIs for local files. Also installs the `aurora-vk` CLI.
{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  enabled = config.lib.neg.enabled "media.audio.slskAutodl";
  slskCfg = config.features.media.audio.slskAutodl;
  homeDir = config.lib.neg.homeDir;
  srcDir = "${inputs.aurora}/integrations/slsk-autodl";

  # Bridge + plugin source live in the aurora repository's own checkout
  # (`integrations/slsk-autodl/`); mutagen writes full ID3/Vorbis tags and embedded covers
  # without re-encoding (ffmpeg stays as a fallback), libnotify reports completions.
  pyWithMutagen = pkgs.python3.withPackages (ps: [
    ps.mutagen # ID3v2.4, FLAC Vorbis/Picture and MP4 tag writer for auto-tagging
  ]);
  runtimePath = lib.makeBinPath [
    pyWithMutagen # runs the bridge, the CLI and mutagen tag writer
    pkgs.ffmpeg # tag-writing fallback by stream copy for uncommon containers
    pkgs.curl # HTTP transport fallback for tools on PATH
    pkgs.coreutils # mkdir/ln for the plugin-link ExecStartPre
    pkgs.libnotify # notify-send desktop completion/failure notices
    pkgs.wl-clipboard # wl-paste for `aurora-vk add --clipboard`
  ];

  taggerProxyExport = lib.optionalString (slskCfg.taggerProxy != "") (
    "export AURORA_TAGS_PROXY=${lib.escapeShellArg slskCfg.taggerProxy}"
  );

  bridgeRunner = pkgs.writeShellScript "aurora-autodl-bridge" ''
    export PATH=${runtimePath}:/run/current-system/sw/bin
    export AURORA_MUSIC_DIR=${homeDir}/music
    ${taggerProxyExport}
    exec ${pyWithMutagen}/bin/python3 ${srcDir}/bridge_server.py
  '';

  # Declarative symlink into Nicotine+'s user plugin folder. `aurora-vk setup-nicotine`
  # enables it in nicotine's config and restarts nicotine once on initial setup; this
  # ExecStartPre keeps the store link fresh across aurora pin bumps without touching GUI.
  pluginLink = pkgs.writeShellScript "aurora-slsk-plugin-link" ''
    dir="${homeDir}/.local/share/nicotine/plugins"
    ${pkgs.coreutils}/bin/mkdir -p "$dir"
    ${pkgs.coreutils}/bin/ln -sfn ${srcDir}/nicotine-plugin "$dir/aurora_slsk"
  '';

  aurora-vk = pkgs.writeShellScriptBin "aurora-vk" ''
    export PATH=${runtimePath}:/run/current-system/sw/bin
    export AURORA_MUSIC_DIR=${homeDir}/music
    ${taggerProxyExport}
    exec ${pyWithMutagen}/bin/python3 ${srcDir}/cli.py "$@"
  '';
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      aurora-vk # aurora-vk: browse/add VK DM music and links to playlists, inspect Soulseek auto-downloads
    ];

    systemd.user.services.aurora-autodl = config.lib.neg.systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartAlways"
      ];
      after = [ "aurora-daemon.service" ];
      wants = [ "aurora-daemon.service" ];
      description = "aurora: Soulseek auto-download bridge for playlists and VK direct messages";
      serviceConfig = {
        ExecStartPre = pluginLink;
        ExecStart = bridgeRunner;
        RestartSec = 5;
      };
    };
  };
}
