##
# Module: media/audio/aurora
# Purpose: aurora — the local MPD player with its own Vulkan UI. The user
# aurora-daemon service owns playback; the window and the launcher are MPD
# clients, so closing or restarting the window never stops the music.
{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  enabled = config.lib.neg.enabled "media.audio.aurora";
  # mod4+f toggles the player the way the scratchpad keys do: the first press starts aurora, the
  # next one parks it out of sight, the one after that brings it back.
  #
  # The window class is `player`, not `aurora`: the crate sets that Wayland app_id itself
  # (~/.local/src/aurora, with_name("player", "player")) and the Hyprland rules in
  # files/gui/hypr/hyprland.lua match `^(player)$`. Matching the binary name here focused
  # nothing, so every press fell through to starting another copy.
  #
  # Hyprland has no "hide this window" dispatcher, and the moves that would emulate one act on the
  # *focused* window only — the legacy `focuswindow`/`movetoworkspacesilent` string dispatchers are
  # not wired in 0.56 at all, so there is no reliable "move that window over there" from a script.
  # The player therefore lives on its own special workspace from the moment it maps (the
  # `workspace = "special:aurora silent"` window rule in files/gui/hypr/hyprland.lua parks it
  # there without yanking the view), and the key simply toggles that workspace: shown = the player
  # is up, hidden = parked. First press starts the player and reveals the workspace once its
  # window actually exists, so a failed launch never leaves an empty special workspace on screen.
  playerClass = "player";
  playerWorkspace = "aurora";
  daemonListen = "127.0.0.1:6600";
  # Where the external plugins live. `environment.sessionVariables` below is the session-wide
  # answer, and a session imports it when it *starts*: a compositor that outlives a `switch` keeps
  # exporting the previous generation's store path, so the player it starts finds the old bundle
  # and says `[plugins] unknown plugin musicbrainz`. This launcher is what starts the player, so it
  # pins the directory its own generation names — the next launch picks up a rebuilt plugin
  # package with no re-login and no compositor restart.
  pluginDir = "${pkgs.neg.aurora-plugins}/lib/aurora/plugins";
  # MPD requires the SOPS password on every connection; the same secret is the
  # user daemon's password, and the launcher hands it to the window via
  # MPD_PASSWORD so it never enters argv or the store.
  hasPassword = config.lib.neg.pathExists "secrets/home/mpd-password.sops.yaml";
  hasMpdPassword = hasPassword && config.sops.secrets ? "mpd-password";
  mpdPasswordPath =
    if hasMpdPassword then config.sops.secrets."mpd-password".path else "/nonexistent";
  daemonPasswordFile =
    if hasMpdPassword then mpdPasswordPath else "${config.lib.neg.homeDir}/.config/aurora/mpd-password";
  # The window is a plain MPD client of the user service; keep its server file
  # pointing at the daemon, with the token on line two (0600).
  auroraClientConfig = pkgs.writeShellScript "aurora-mpd-client" ''
    set -eu
    conf="$HOME/.config/aurora/mpd"
    tmp="$conf.$$"
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/aurora"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    {
      printf '%s\n' ${lib.escapeShellArg daemonListen}
      if [ -r ${lib.escapeShellArg daemonPasswordFile} ] && [ -s ${lib.escapeShellArg daemonPasswordFile} ]; then
        ${pkgs.coreutils}/bin/cat ${lib.escapeShellArg daemonPasswordFile}
      fi
    } > "$tmp"
    ${pkgs.coreutils}/bin/chmod 600 "$tmp"
    ${pkgs.coreutils}/bin/mv -f "$tmp" "$conf"
    trap - EXIT
  '';
  # The live instrument's producer. `pw-record` taps `game-stereo`'s monitor (`stream.capture.sink
  # = true`, otherwise WirePlumber links it to the C920 mic). The Python pump never blocks
  # `pw-record` on a full/unopened FIFO, and `--latency 256` (in aurora-scope-feed.py) matches the
  # RME's 256-frame period — the default 100 ms request left link xruns on `aurora-scope`.
  # `-a` keeps the `.snd` header out of the raw f32 stream. `scopeRate` is also passed to `aurora-focus`.
  scopeRate = 48000;
  scopeFeed = pkgs.writeShellScript "aurora-scope-feed" ''
    set -eu
    fifo="''${XDG_RUNTIME_DIR:?}/aurora-scope"
    # The player opens the path but never creates it, so the pipe is ours to make: a fresh session
    # would otherwise have a producer with nowhere to write.
    [ -p "$fifo" ] || { rm -f "$fifo"; mkfifo -m 0600 "$fifo"; }
    exec ${pkgs.python3}/bin/python3 ${config.lib.neg.path "files/media/aurora-scope-feed.py"} \
      "$fifo" ${toString scopeRate} ${lib.getExe' pkgs.pipewire "pw-record"}
  '';
  aurora-focus = pkgs.writeShellScriptBin "aurora-focus" ''
    set -eu
    # See `pluginDir`: the session's copy of this variable is older than the last switch.
    export AURORA_PLUGIN_DIR=${lib.escapeShellArg pluginDir}
    # The persistent aurora-mpris unit owns the bus; keep this window's sidecar off it.
    export AURORA_MPRIS_HEADLESS=1
    # Join the persistent user daemon instead of starting a private local server.
    ${auroraClientConfig}
    if [ -r ${lib.escapeShellArg mpdPasswordPath} ]; then
      export MPD_PASSWORD="$(${pkgs.coreutils}/bin/cat ${lib.escapeShellArg mpdPasswordPath})"
    fi
    ${lib.getExe' pkgs.systemd "systemctl"} --user start aurora-daemon.service aurora-mpris.service > /dev/null 2>&1 || true
    hyprctl=${pkgs.hyprland}/bin/hyprctl
    jq=${pkgs.jq}/bin/jq
    up() { $hyprctl clients -j 2>/dev/null | $jq -e --arg c ${lib.escapeShellArg playerClass} 'any(.[]; .class == $c)' > /dev/null; }
    shown() { $hyprctl monitors -j 2>/dev/null | $jq -e --arg w "special:${playerWorkspace}" 'any(.[]; .specialWorkspace.name == $w)' > /dev/null; }

    if ! up; then
      # Start detached, so the launcher does not hold the window. `--scope-rate` names the rate
      # `scopeFeed` above writes at: the instrument's scale is only as good as this number, and the
      # daemon's own `audio:` line is not the one to trust for it.
      setsid ${pkgs.neg.aurora}/bin/aurora --scope-rate=${toString scopeRate} "$@" > /dev/null 2>&1 < /dev/null &
      # Wait for the window to map (the rule parks it on the workspace, it is not shown yet).
      i=0
      while [ "$i" -lt 150 ] && ! up; do
        sleep 0.2
        i=$((i + 1))
      done
      up || exit 1
    fi
    # The key owns both halves: the same press shows and hides the player.
    $hyprctl dispatch ${lib.escapeShellArg ''hl.dsp.workspace.toggle_special("${playerWorkspace}")''}
    # Hiding parks the player, and the press is finished: the pointer stays where the user left it.
    # Showing hands the screen to the player, so the pointer goes with the screen — to the middle of
    # the window, read out of the client list because nothing else lives on this workspace.
    # `cursor:warp_on_change_workspace` does not do this for a special workspace (measured on
    # 0.56.2: the toggle leaves the pointer where it was), so the move is explicit.
    shown || exit 0
    pos=$($hyprctl clients -j 2>/dev/null | $jq -r --arg c ${lib.escapeShellArg playerClass} \
      '[.[] | select(.class == $c)][0] | "\(.at[0] + ((.size[0] / 2) | floor)) \(.at[1] + ((.size[1] / 2) | floor))"')
    [ -n "$pos" ] || exit 0
    x=''${pos% *}
    y=''${pos#* }
    $hyprctl dispatch "hl.dsp.cursor.move({ x = $x, y = $y })"
  '';
in
{
  imports = [ inputs.aurora.nixosModules.aurora-daemon ];
  config = lib.mkIf enabled {
    # aurora-daemon is the only password-authenticated MPD endpoint now; clients
    # (mpc wrapper, scrobblers, bridges, mpd-voice) read this same secret.
    sops.secrets."mpd-password" = lib.mkIf hasPassword {
      sopsFile = config.lib.neg.path "secrets/home/mpd-password.sops.yaml";
      format = "yaml";
      key = "password";
      owner = config.lib.neg.mainUser;
      mode = "0400";
    };

    services.aurora-daemon = {
      enable = true;
      package = pkgs.neg.aurora;
      listen = daemonListen;
      musicDir = "${config.lib.neg.homeDir}/music";
      passwordFile = daemonPasswordFile;
    };
    # Keep the window's server file in step with the daemon, including on a fresh home.
    systemd.user.services.aurora-daemon.serviceConfig.ExecStartPost = auroraClientConfig;
    # Bit-perfect playback forces clock.rate to 44.1/48 kHz; never leave it forced after stop.
    systemd.user.services.aurora-daemon.serviceConfig.ExecStopPost =
      "${lib.getExe' pkgs.pipewire "pw-metadata"} -n settings 0 clock.force-rate 0";

    # MPRIS outlives the window: the standalone bridge polls the daemon and answers transport
    # calls itself, while the window's sidecar stays protocol-alive and off the bus.
    systemd.user.services.aurora-mpris = config.lib.neg.systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartOnFailure"
      ];
      after = [ "aurora-daemon.service" ];
      description = "aurora: persistent MPRIS bridge for the daemon";
      serviceConfig = {
        ExecStart = "${lib.getExe' pkgs.neg.aurora-plugins "aurora-mpris"} --standalone --mpd=${daemonListen} --password-file=${daemonPasswordFile} --music-dir=${config.lib.neg.homeDir}/music --bus=org.mpris.MediaPlayer2.aurora";
        RestartSec = 2;
      };
    };

    environment.systemPackages = lib.mkAfter [
      pkgs.neg.aurora # aurora: MPD player with a Vulkan UI (winit + ash + cosmic-text)
      pkgs.neg.aurora-headphones # headphones: the model catalogue CLI (apply/import/export)
      pkgs.neg.aurora-plugins # the eight external plugins: autodj, lyrics, mpris, musicbrainz, notify, remaining, scrobble and spectroscope
      aurora-focus # what mod4+f runs: focus the player, or start it if it is not up
    ];

    # The scope's producer, as a session service rather than a child of the player: the pipe is a
    # resource of the session, and a player that restarts has to find it already flowing. With no
    # reader it discards samples and retries the FIFO every 0.5 s; `audioGraph` orders it after
    # PipeWire and WirePlumber.
    systemd.user.services.aurora-scope = config.lib.neg.systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "audioGraph"
        "restartAlways"
      ];
      description = "aurora: the playing audio as numbers on the scope FIFO";
      serviceConfig = {
        ExecStart = scopeFeed;
        # A PipeWire restart takes the capture stream away and `pw-record` exits; the preset wants
        # the unit back whatever the exit looked like, and this is the pause between attempts.
        RestartSec = 2;
      };
    };

    # The player asks the compositor for a translucent window: the swapchain uses a
    # premultiplied alpha mode and the frame's own ground carries the alpha, so what is behind
    # the window survives. Blurring that backdrop is the compositor's half, and it is what makes
    # the window read as glass instead of as a see-through hole.
    environment.sessionVariables.AURORA_WINDOW_OPACITY = "0.92";

    # The eight plugins that talk to the rest of the machine — notifications, scrobbling, MPRIS, the
    # queue's time left and its top-up, the lyrics line, the release lookup and the spectrogram —
    # are programs in a repository of their own, and the player finds them by looking in a plugin
    # directory: one directory per plugin, its `plugin.json` and the program beside it. The package
    # installs all eight under `$out/lib/aurora/plugins`, and this variable is the session-wide
    # answer of the contract — a rebuilt plugin is picked up by the next player start, with no
    # rebuild of the player. The launcher above names the same directory from its own generation,
    # for the session that outlived a switch. An explicitly empty value means "no external
    # plugins", which is what a capture that must not depend on the machine says.
    environment.sessionVariables.AURORA_PLUGIN_DIR = pluginDir;
    # The window sidecar yields the MPRIS bus to the persistent aurora-mpris unit.
    environment.sessionVariables.AURORA_MPRIS_HEADLESS = "1";
  };
}
