{
  lib,
  neg,
  config,
  pkgs,
  ...
}:
let
  systemdUser = neg.systemdUser lib;

  # The notification binaries are their own project now
  # (github:neg-serg/telegram-notify, consumed as the `telegram-notify` flake
  # input, `overlays/tools.nix`). These units only supply the paths,
  # chat ids and secret files through the environment — the contract the
  # binaries were written to — so a change in `src/` there needs no edit here.

  # Alertmanager Telegram webhook bridge: an HTTP server on 127.0.0.1:9094 that
  # forwards every Alertmanager webhook notification to the Telegram chat, one
  # emoji-prefixed line per alert. Rust (pkgs.neg.telegram-notify); the two
  # secret paths come from the environment the wrapper exports, and are re-read
  # per request so a chat-id change needs no restart.
  webhookTokenPath = "/var/lib/telegram-alert-bridge/webhook-token";
  webhookTokenDir = builtins.dirOf webhookTokenPath;
  telegramBridgeScript = pkgs.writeShellScript "telegram-alert-bridge" ''
    export BRIDGE_TOKEN_PATH=${config.trantor.telegram.botTokenPath}
    export BRIDGE_CHAT_ID_PATH=${config.trantor.telegram.chatIdPath}
    export BRIDGE_AUTH_TOKEN_PATH=${webhookTokenPath}
    exec ${lib.getExe' pkgs.neg.telegram-notify "telegram-alert-bridge"} "$@"
  '';

  # Sends the "trantor booted" notice exactly once per real boot. The unit is
  # wanted by multi-user.target, and nixos-rebuild switch re-runs it every
  # time, so a marker in /run (tmpfs, cleared on reboot) guards the send.
  telegramBootNotifyScript = pkgs.writeShellApplication {
    name = "telegram-notify-boot";
    runtimeInputs = [ pkgs.coreutils ]; # test/touch of the /run marker
    text = ''
      set -euo pipefail

      MARKER="/run/telegram-notify-boot.sent"
      [ -e "$MARKER" ] && exit 0

      printf '%s' "🚀 trantor: booted" | ${lib.getExe config.trantor.telegram.sender} --stdin
      touch "$MARKER"
    '';
  };

  # Pleamar pill panel state (user neg): the panel writes this state and the
  # calendar event; the Telegram reminder and the pill bot mirror marks in both
  # directions (panel <-> chat). The file moved with the shell's rename, so both
  # scripts below fall back to the legacy ~/.local/state/quickshell/ path while
  # the new one does not exist — a mark recorded before the rename is not lost.
  pillPanelStateFile = "${config.lib.neg.homeDir}/.local/state/pleamar/pill-tracker.json";
  pillPanelStateDir = "${config.lib.neg.homeDir}/.local/state/pleamar";
  pillPanelLegacyStateFile = "${config.lib.neg.homeDir}/.local/state/quickshell/pill-tracker.json";
  pillPanelIcsDir = "${config.lib.neg.homeDir}/.config/vdirsyncer/calendars/pills";
  pillPanelUser = "neg";
  pillUid = toString config.users.users.${pillPanelUser}.uid;

  # Personal wiki the bot reads and writes: the zk notebook plus the `nb`
  # sync script. The unit runs as root, so the bot drops to the desktop user
  # for every write and for zk/nb (new notes must stay neg-owned, and git
  # needs that user's HOME for its SSH config and key).
  notesDir = "${config.lib.neg.homeDir}/notes";
  notesUserBin = "${config.lib.neg.homeDir}/.local/bin/nb";
  # Semantic search over the notes embedding index (read-only for the bot; the
  # index is refreshed by hand with `rag-search index`).
  ragUserBin = "${config.lib.neg.homeDir}/.local/bin/rag-search";

  # Herdr farm control (telegram-notify `src/herdr.rs`): the bot shells
  # out to the user's herdr CLI and drops to that user with runuser, so the
  # socket path and the owner are explicit. Gated by the flag that installs
  # Herdr; without it the bot reports the feature as off instead of calling a
  # missing binary.
  herdrEnv =
    if config.lib.neg.enabled "dev.ai.herdr" then
      ''
        export PILL_BOT_HERDR=1
        export PILL_BOT_HERDR_BIN=${lib.getExe pkgs.herdr}
        export PILL_BOT_HERDR_SOCKET=${config.lib.neg.homeDir}/.config/herdr/herdr.sock
        export PILL_BOT_HERDR_USER=${pillPanelUser}
      ''
    else
      ''
        export PILL_BOT_HERDR=0
      '';

  # Daily 12:00 pill reminder: a Telegram message with an inline "Mark taken"
  # button that telegram-pill-bot turns into a confirmation. Skipped when the
  # panel already recorded today's dose, and its message id is remembered so the
  # bot can edit that same message when the dose is marked from the panel. The
  # paths it needs (panel state, the two decrypted secrets, its state dir) come
  # from the wrapper's environment; the Rust binary carries no substitution.
  pillReminderScript = pkgs.writeShellScript "telegram-pill-reminder" ''
    export PILL_PANEL_STATE=${pillPanelStateFile}
    export PILL_PANEL_LEGACY_STATE=${pillPanelLegacyStateFile}
    export PILL_BOT_TOKEN_PATH=${config.trantor.telegram.botTokenPath}
    export PILL_CHAT_ID_PATH=${config.trantor.telegram.chatIdPath}
    export PILL_STATE_DIR=/var/lib/telegram-pill-reminder
    exec ${lib.getExe' pkgs.neg.telegram-notify "telegram-pill-reminder"} "$@"
  '';

  # Pill bot: long-polls getUpdates and turns a "pill_taken" press into a
  # confirmation edit plus a dated state-log line; it is also the panel <-> chat
  # bridge in both directions. The same loop answers text messages: /status is a
  # deterministic monitoring snapshot, anything else goes to the loopback-only
  # llama-swap model, and the notes commands (/note, /notes, /nb — `nb` commits
  # through the sing-box proxy — plus read-only /notes find) work the zk notebook.
  pillBotScript = pkgs.writeShellScript "telegram-pill-bot" ''
    export PILL_BOT_TOKEN_PATH=${config.trantor.telegram.botTokenPath}
    export PILL_BOT_CHAT_ID_PATH=${config.trantor.telegram.chatIdPath}
    export PILL_BOT_PANEL_STATE=${pillPanelStateFile}
    export PILL_BOT_PANEL_STATE_LEGACY=${pillPanelLegacyStateFile}
    export PILL_BOT_ICS_DIR=${pillPanelIcsDir}
    export PILL_BOT_OWNER=${pillPanelUser}
    export PILL_BOT_HOME=/home/${pillPanelUser}
    export PILL_BOT_NOTES_DIR=${notesDir}
    export PILL_BOT_NB=${notesUserBin}
    export PILL_BOT_RAG=${ragUserBin}
    # systemd does not inherit the login environment: pass the same managed
    # reranker settings that cli/envs.nix gives to the user's interactive calls.
    export RAG_RERANK_MODEL=${config.services.llama-rerank.model}
    export RAG_RERANK_PORT=${toString config.services.llama-rerank.port}
    export PILL_BOT_STATE_DIR=/var/lib/telegram-pill-bot
    export PILL_BOT_LAST_MESSAGE=/var/lib/telegram-pill-reminder/last-message.json
    export PILL_BOT_LLM_URL=${config.trantor.telegram.llmEndpoint}
    export PILL_BOT_LLM_MODEL=${config.trantor.telegram.llmModel}
    export PILL_BOT_ACTION_MODEL=${config.trantor.telegram.llmModel}
    # Owner-only "disable auto-deploy" callback from the rollout reports.
    export PILL_BOT_CALLBACK_DATA=rollout:disable
    # Explicit uid and no nested sh -c: root's shell expanded $(id -u) to 0 before
    # runuser ran, so systemctl --user failed under neg and reported false success.
    export PILL_BOT_CALLBACK_HOOK='runuser -u ${pillPanelUser} -- env XDG_RUNTIME_DIR=/run/user/${pillUid} DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${pillUid}/bus systemctl --user stop nixos-rollout-watch.timer'
    export PILL_BOT_CALLBACK_REPLY='Auto-deploy disabled (nixos-rollout-watch.timer stopped). Re-enable with `systemctl --user start nixos-rollout-watch.timer`.'
    # The curl cap on one model call (both /ask and /do read it). The 27B takes
    # 2-3 min for a long answer once llama-swap cold-loads it; the old 180 s
    # default cut real answers off with "curl: (28) ... 0 bytes received".
    export PILL_BOT_LLM_TIMEOUT=600
    export PILL_BOT_RT_PY=/home/${pillPanelUser}/.dsh/skills/rutracker/scripts/.venv/bin/python
    export PILL_BOT_RT_SCRIPT=/home/${pillPanelUser}/.dsh/skills/rutracker/scripts/rt.py
    export PILL_BOT_DESKTOP_USER=${pillPanelUser}
    export PILL_BOT_XDG_RUNTIME_DIR=/run/user/${toString config.users.users.${pillPanelUser}.uid}
    export PILL_BOT_WAYLAND_DISPLAY=wayland-1
    export PILL_BOT_HYPRCTL=${pkgs.hyprland}/bin/hyprctl
    export PILL_BOT_GRIM=${pkgs.grim}/bin/grim
    export PILL_BOT_ALERTMANAGER_URL=http://127.0.0.1:${toString config.monitoring.alertmanager.port}/api/v2/alerts
    ${herdrEnv}
    exec ${lib.getExe' pkgs.neg.telegram-notify "telegram-pill-bot"} "$@"
  '';

  # Telegram alert scanner: Rust binary (pkgs.neg.telegram-notify) on a
  # one-minute timer. Posts Alertmanager wire format
  # ({labels: {alertname, severity}, annotations: {summary}, startsAt}) for
  # (1) newly failed systemd units against a persisted snapshot, (2) OOM kills
  # from the kernel journal with a forward-only cursor, (3) sshd brute-force
  # attempts (>3 per scan window -> one alert).
  telegramAlertScannerScript = lib.getExe' pkgs.neg.telegram-notify "telegram-alert-scanner";

  # Sandbox the bridge and the pill bot share: both read the two SOPS secrets
  # (root, 0400 under /run/secrets), answer on loopback and shell out to curl.
  # The per-service blocks below add only what differs (ProtectHome, the
  # writable panel paths, the capability set).
  commonHardening = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "strict";
    ProtectKernelTunables = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    ProtectHostname = true;
    ProtectProc = "invisible";
    RestrictSUIDSGID = true;
    RestrictRealtime = true;
    RestrictNamespaces = true;
    LockPersonality = true;
    RemoveIPC = true;
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
      "AF_NETLINK"
    ];
    SystemCallFilter = [ "@system-service" ];
    SystemCallArchitectures = "native";
  };
in
{
  config = lib.mkIf config.trantor.telegram.enable (
    lib.mkMerge [
      { monitoring.alertmanager.enable = true; }

      (systemdUser.mkTimer {
        name = "telegram-alert-scanner";
        description = "Scan failed units, OOM kills and sshd brute-force attempts into Alertmanager";
        timerDescription = "Run the Telegram alert scanner every minute";
        script = telegramAlertScannerScript;
        onCalendar = "*-*-* *:*:00";
        networkOnline = false;
        after = [ "alertmanager.service" ];
        wantedBy = [ "multi-user.target" ];
        restartSec = 10;
        # Journal access requires root; keeps the snapshot/cursor files under
        # /var/lib/telegram-alert-scanner.
        stateDirectory = "telegram-alert-scanner";
      })

      # The timer fires every minute, so systemd logs three INFO records per
      # run (Starting / Finished / Deactivated) — ~4.3k lines/day of pure
      # lifecycle. The manager applies the unit's LogLevelMax to its own
      # messages about the unit, so notice drops that churn while the scanner's
      # own warnings and errors still land in the journal.
      { systemd.services.telegram-alert-scanner.serviceConfig.LogLevelMax = "notice"; }

      # Telegram "trantor booted" notice, off the boot critical path on purpose:
      # the sender blocks until the user-session socks proxy (127.0.0.1:10808)
      # answers, so as a multi-user.target dependency it held that target for
      # 20-45 s on every boot. The timer fires it after boot, the sender's own
      # retry loop (12 x 5 s) covers the proxy coming up at login, and the /run
      # marker makes it once per real boot rather than once per switch.
      (systemdUser.mkTimer {
        name = "telegram-notify-boot";
        description = "Send a Telegram message that trantor has booted";
        timerDescription = "Fire the boot notice shortly after boot, off the boot critical path";
        script = lib.getExe telegramBootNotifyScript;
        onBootSec = "20s";
        restartSec = 300;
      })

      # Telegram pill reminder: daily at 12:00 with a confirm button that
      # telegram-pill-bot turns into a "taken" confirmation. The script itself
      # guards "at most one send per day".
      (systemdUser.mkTimer {
        name = "telegram-pill-reminder";
        description = "Send the daily 12:00 pill reminder to Telegram";
        timerDescription = "Daily 12:00 pill reminder";
        script = "${pillReminderScript}";
        onCalendar = "*-*-* 12:00:00";
        restart = null;
        stateDirectory = "telegram-pill-reminder";
      })

      {
        # The panel state directory the pill bot writes as root: the panel owns
        # the file, the directory itself is declared here so the bot has
        # somewhere to create it (it does not exist on a fresh session).
        systemd.tmpfiles.rules = [
          "d ${pillPanelStateDir} 0755 ${pillPanelUser} ${pillPanelUser} - -"
          "d ${webhookTokenDir} 0700 root root - -"
        ];

        # Shared webhook secret for bridge and Alertmanager (Linux TCP has no
        # SO_PEERCRED uid). Created once before switch restarts services, so
        # `LoadCredential` on alertmanager.service always finds it on disk.
        system.activationScripts.telegramAlertBridgeToken = lib.stringAfter [ "var" ] ''
          (
            ${pkgs.coreutils}/bin/install -d -m 0700 -o root -g root ${webhookTokenDir}
            if [ ! -s ${webhookTokenPath} ]; then
              umask 077
              ${lib.getExe pkgs.openssl} rand -hex 24 > ${webhookTokenPath}
            fi
            ${pkgs.coreutils}/bin/chmod 0600 ${webhookTokenPath}
          )
        '';

        systemd.services.alertmanager.serviceConfig.LoadCredential = [
          "bridge-token:${webhookTokenPath}"
        ];

        systemd.services."telegram-alert-bridge" = systemdUser.mkSystemService {
          description = "Alertmanager Telegram webhook bridge";
          documentation = [
            "https://prometheus.io/docs/alerting/latest/configuration/#webhook_config"
          ];
          presets = [ "restartOnFailure" ];
          after = [
            "network-online.target"
            "alertmanager.service"
          ];
          wants = [ "network-online.target" ];
          wantedBy = [ "multi-user.target" ];
          # Reads the two SOPS secrets and the root-only webhook token (0600
          # root:root), answers on 127.0.0.1:9094 and shells out to curl; all
          # paths are read-only and no capabilities are needed.
          serviceConfig = commonHardening // {
            ExecStart = "${telegramBridgeScript}";
            RestartSec = 5;
            ProtectHome = true;
            CapabilityBoundingSet = "";
            AmbientCapabilities = [ ];
            # Bounds memory and child curl processes even on malformed input.
            MemoryMax = "128M";
            TasksMax = 64;
          };
        };

        # Telegram bot: long-polls callback queries for the reminder button and
        # text messages for /status, the notes commands, local-model answers
        # and the Herdr farm (/herdr: panes, agents, prompt/run).

        systemd.services."telegram-pill-bot" = {
          description = "Telegram assistant: pill buttons, /status, notes, local-model answers and Herdr farm control";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          wantedBy = [ "multi-user.target" ];
          # /status shells out to zpool; notes need zk and ripgrep, and `nb`
          # runs git/ssh through the user's ProxyCommand. rag-search's package
          # pins its own Python interpreter. systemctl, df, date and id are
          # already available.
          path = [
            pkgs.zfs
            pkgs.zk
            pkgs.ripgrep
            pkgs.git
            pkgs.util-linux # runuser: drop from root to the notebook owner
            pkgs.openssh
            pkgs.netcat-openbsd # ssh ProxyCommand for github.com
            pkgs.hyprland # hyprctl for /screenshot
            pkgs.grim # window capture for /screenshot
          ];
          # Same sandbox as the bridge, but this one legitimately writes into the
          # panel and the notes notebook, handing every file back to neg:
          # CAP_DAC_OVERRIDE traverses the 0700 home, CAP_CHOWN/CAP_FOWNER chown
          # then chmod those files, CAP_SETUID/SETGID let runuser drop to neg, and
          # CAP_SYS_RESOURCE is needed because pam_limits raises neg's hard
          # rlimits there — without it runuser dies with "cannot open session".
          serviceConfig = commonHardening // {
            ExecStart = "${pillBotScript}";
            Restart = "always";
            RestartSec = 5;
            StateDirectory = "telegram-pill-bot";
            ProtectHome = "read-only";
            # The state directory, not the file: on the first boot after the
            # rename the file does not exist yet and `-` would leave the whole
            # directory read-only, so the bot could not write its own state.
            # The notes tree is a writable island inside the read-only home:
            # zk edits `.zk/notebook.db` there, and `git pull/push` writes its
            # objects and refs into the same repository.
            ReadWritePaths = [
              "-${pillPanelStateDir}"
              "-${pillPanelIcsDir}"
              "-${notesDir}"
            ];
            CapabilityBoundingSet = [
              "CAP_CHOWN"
              "CAP_DAC_OVERRIDE"
              "CAP_FOWNER"
              "CAP_SETGID"
              "CAP_SETUID"
              "CAP_SYS_RESOURCE"
            ];
            AmbientCapabilities = [ ];
          };
        };
      }
    ]
  );
}
