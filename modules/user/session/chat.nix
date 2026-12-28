{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  proxyEnabled = config.lib.neg.enabled "net.proxy";
  systemdUser = neg.systemdUser lib;

  # On-demand launchers: the Telegram and tdl closures stay out of the system
  # closure. The first run builds the matching flake package and registers a GC
  # root in $HOME; later runs exec the binary directly. The wrapper itself
  # references only nix, so system-path stays small.
  onDemand = config.lib.neg.onDemand pkgs;

  telegram = onDemand {
    name = "telegram-desktop";
    attr = "telegram-desktop";
    binary = "Telegram";
  };
  telegramProxy = onDemand {
    name = "telegram-desktop-proxy";
    attr = "telegram-desktop-proxy";
  };

  # A restarted pipewire-pulse leaves Telegram's libpulse context dead: MPRIS
  # reports Playing at position 0 while PipeWire has no Telegram stream. The
  # HDSPe DMA recovery (just hdspe-reset) is the usual trigger; restart the app
  # once the server is back, but never a Telegram started after that server.
  telegramAudioReconnect = pkgs.writeShellApplication {
    name = "telegram-audio-reconnect";
    runtimeInputs = [
      pkgs.coreutils # sleep and tr for the wait and process-age checks
      pkgs.procps # ps/pgrep to find Telegram and read process ages
      pkgs.systemd # systemctl/systemd-run for the user manager
    ];
    text = ''
      set -euo pipefail

      if [ -z "''${XDG_RUNTIME_DIR:-}" ]; then
        exit 0
      fi
      marker="$XDG_RUNTIME_DIR/telegram-audio-reconnect.stopped"

      if [ "''${1:-}" = "--mark-stopped" ]; then
        touch "$marker" || true
        exit 0
      fi
      # Only a stop of pipewire-pulse creates the marker: the socket-activated
      # first start of a session must not kill a freshly launched Telegram.
      if [ ! -e "$marker" ]; then
        exit 0
      fi
      rm -f "$marker"

      pulse_pid=$(systemctl --user show -p MainPID --value pipewire-pulse.service)
      if [ -z "$pulse_pid" ] || [ "$pulse_pid" = 0 ]; then
        exit 0
      fi
      pulse_age=$(ps -o etimes= -p "$pulse_pid" 2>/dev/null | tr -d '[:space:]' || true)
      if [ -z "$pulse_age" ]; then
        exit 0
      fi

      mapfile -t running < <(pgrep -x '.Telegram-wrapp' || true)
      if [ "''${#running[@]}" -eq 0 ]; then
        exit 0
      fi

      stale=()
      for pid in "''${running[@]}"; do
        tg_age=$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d '[:space:]' || true)
        if [ -n "$tg_age" ] && ((tg_age > pulse_age + 5)); then
          stale+=("$pid")
        fi
      done
      if [ "''${#stale[@]}" -eq 0 ]; then
        exit 0
      fi

      # Preserve the launcher: proxychains uses the store binary directly,
      # while the normal on-demand launcher execs through its $HOME root.
      args=$(ps -o args= -p "''${stale[0]}" 2>/dev/null || true)
      case "$args" in
        *"/nix-apps/telegram-desktop/bin/Telegram"*)
          launcher="${lib.getExe telegram}"
          ;;
        *"/bin/Telegram"*)
          launcher="${lib.getExe telegramProxy}"
          ;;
        *)
          launcher="${lib.getExe telegram}"
          ;;
      esac

      for pid in "''${stale[@]}"; do
        kill -TERM "$pid" 2>/dev/null || true
      done
      for pid in "''${stale[@]}"; do
        for ((i = 0; i < 50; i++)); do
          kill -0 "$pid" 2>/dev/null || break
          sleep 0.1
        done
        if kill -0 "$pid" 2>/dev/null; then
          printf 'Telegram pid %s did not exit after SIGTERM\n' "$pid" >&2
          exit 1
        fi
      done

      # A transient unit keeps the new GUI process out of this oneshot's
      # cgroup, so systemd does not kill it when the oneshot completes.
      systemd-run --user --quiet --collect --service-type=exec \
        --unit="telegram-desktop-audio-$$" \
        --description="Telegram Desktop (relaunched after PipeWire Pulse restart)" \
        -- "$launcher"
    '';
  };
in
lib.mkIf (config.lib.neg.enabled "web.chat") {
  environment.systemPackages = [
    # Telegram CLI downloader/uploader, built on first call like the GUI.
    (onDemand {
      name = "tdl";
      attr = "tdl";
    })

    # Terminal Telegram client (npm package on Node 26); built on first run.
    (onDemand {
      name = "tuigram";
      attr = "tuigram";
    })

    telegram
    # Without %U GAppInfo drops URI arguments, so tg:// links only raised the window.
    (pkgs.makeDesktopItem {
      name = "org.telegram.desktop";
      desktopName = "Telegram";
      exec = "telegram-desktop -- %U";
      icon = "telegram";
      categories = [
        "Network"
        "InstantMessaging"
      ];
      mimeTypes = [
        "x-scheme-handler/tg"
        "x-scheme-handler/tonsite"
        "x-scheme-handler/ton"
      ];
    })
  ]
  ++ lib.optionals proxyEnabled [
    pkgs.proxychains # Force any app through SOCKS5 proxy via LD_PRELOAD

    telegramProxy
    (pkgs.makeDesktopItem {
      name = "telegram-desktop-proxy";
      desktopName = "Telegram (via proxy)";
      exec = "telegram-desktop-proxy";
      icon = "telegram";
      categories = [
        "Network"
        "InstantMessaging"
      ];
    })
  ];

  # pipewire-pulse is socket-activated on the first audio client; the stop
  # marker distinguishes a real server restart from that initial start.
  systemd.user.services =
    let
      pipewireEnabled = config.services.pipewire.enable && config.services.pipewire.pulse.enable;
    in
    lib.optionalAttrs pipewireEnabled {
      "telegram-audio-reconnect" = systemdUser.mkUserService {
        description = "Restart Telegram after the PipeWire Pulse server restarts";
        presets = [ "oneshot" ];
        after = [ "pipewire-pulse.service" ];
        partOf = [ "pipewire-pulse.service" ];
        wantedBy = [ "pipewire-pulse.service" ];
        serviceConfig = {
          ExecStart = lib.getExe telegramAudioReconnect;
        };
      };
      "pipewire-pulse".serviceConfig.ExecStopPost = [
        "${lib.getExe telegramAudioReconnect} --mark-stopped"
      ];
    };
}
