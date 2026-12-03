##
# Module: user/nix-maid/sys/user-services/rollout-watch
# Purpose: deploy committed changes to the /etc/nixos checkout without a human
# in the loop. Every `interval` the watcher compares HEAD with the state it last
# handled, runs the repo's own `just check-fast` gate, builds the host toplevel and
# hands the verified store path to the root-owned nixos-agent-rollout service
# (modules/security/agent-switch.nix) — the same path an agent uses by hand in
# .agent/workflows/rebuild.md, now on a timer. The report goes to ntfy, the
# desktop and Telegram. Telegram is the one channel the user unit cannot reach
# on its own: the bot token is root-only (0400), so the watcher queues the
# message and a root oneshot drains the queue through the shared sender.
#
# Why: every change used to end with "now run the switch yourself". The human
# was the last step of every rollout; the timer removes that step while keeping
# the gates (clean tree on the deploy branch, `just check-fast`, and the built-path
# check inside the unit, which still refuses a tree that no longer builds the
# requested artifact).
#
# Gate choice: `just check-fast` (the same check set as `just check`, evaluated
# and built in parallel) and deliberately not `just lint`. `just check` evaluates
# every flake output before it builds the checks; the watcher only needs the
# checks, and `nix-fast-build` skips what a substituter already has. Measured
# 2026-12-01: 2.84 s `just check` vs 0.12 s `just check-fast` on the same tree.
# Both substitute: neither proves the toolchain compiles from source — that is
# `just check-source`, a manual gate. Lint's tool set depends on the caller's PATH — the system
# rustfmt disagrees with `just lint` about four packages even though the
# commit passed lint in the author's shell — and a lint failure does not make
# the system unbootable. Eval and the checks do.
#
# Cost, spelled out: anything that can write /etc/nixos can now get root
# without even asking, because the switch request is written by the timer, not
# by a human. The gates are `just check-fast` plus the risky-path list, not a
# signature. Flip features.system.rolloutWatch.enable off (and switch once by
# hand) to stop it.
#
# Behaviour notes:
#   - only a clean tree on `branch` is deployed; a dirty tree, another branch
#     or a detached HEAD is left alone and no notification is sent (nothing to
#     report: the human is working);
#   - a manual switch, an agent rollout or a rollback between two ticks rebases
#     the watcher on HEAD instead of fighting it;
#   - the same HEAD is handled once: a failed check or build is not retried
#     every tick, only when a new commit arrives;
#   - state and the logs of the last check/build live in
#     $XDG_STATE_HOME/nixos-rollout-watch (default ~/.local/state).
#
# Key options: features.system.rolloutWatch.{enable,branch,interval,riskyPaths,
# ntfyUrl,desktopNotify,telegramSender}.
# Dependencies: features.security.agentSwitch (the unit it triggers), the repo's
# Justfile (`just check-fast`), config.nix.package.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkIf
    getExe
    escapeShellArg
    ;
  cfg = config.features.system.rolloutWatch;

  # Telegram delivery needs the bot token, which is a root-only secret (owner
  # root, mode 0400 in hosts/trantor/telegram.nix): the user-level watcher
  # cannot call the shared sender. It queues a message into a group-writable
  # inbox instead, and a path unit starts a root oneshot that drains the queue
  # through that sender. The only privilege the queue adds is "the desktop user
  # can send a Telegram message as the bot", which is what any notification
  # channel already allows.
  telegramEnabled = cfg.telegramSender != null;
  telegramInbox = "/var/lib/nixos-rollout-telegram/inbox";
  telegramUser = config.lib.neg.mainUser;
  telegramGroup = config.users.users.${telegramUser}.group;

  telegramDrain = pkgs.writeShellApplication {
    name = "nixos-rollout-telegram-drain";
    runtimeInputs = [
      pkgs.coreutils # cat/mktemp/rm for the queue and temporary HTML body
      pkgs.util-linux # setpriv: read the group-writable queue without root privileges
    ];
    text = ''
      set -euo pipefail
      sender=${escapeShellArg (if telegramEnabled then getExe cfg.telegramSender else "/bin/false")}
      # Ask the sender to attach the disable button to these reports.
      export TELEGRAM_SEND_ROLLOUT=1
      inbox=${escapeShellArg telegramInbox}
      queue_user=${escapeShellArg telegramUser}
      queue_group=${escapeShellArg telegramGroup}

      # A queue writer can replace msg-* with a symlink. Open it as the queue
      # user, never as root: even a link to a root-only file is then unreadable.
      # One read also avoids mixing different files through a check/read race.
      queue_read() {
        setpriv --reuid "$queue_user" --regid "$queue_group" --clear-groups --no-new-privs \
          cat -- "$1"
      }

      # The path unit fires on every new file; drain whatever is queued and
      # delete each message even when delivery fails (a failing Telegram must
      # not turn into an ever-retrying queue).
      #
      # Two shapes arrive here: the current one starts with a marker line and
      # carries an HTML body (bold sections, inline code, an expandable log),
      # and the pre-2026-11 one is "<title>\n<body>" plain text. Both are
      # delivered, so a message queued by the previous generation during the
      # switch that installs this script is not lost.
      shopt -s nullglob
      for msg in "$inbox"/msg-*; do
        if ! content=$(queue_read "$msg"); then
          echo "telegram: cannot read queued message as $queue_user: $msg" >&2
          rm -f -- "$msg"
          continue
        fi
        if [[ "$content" == *$'\n'* ]]; then
          title=''${content%%$'\n'*}
          body=''${content#*$'\n'}
        else
          title=$content
          body=""
        fi

        if [ "$title" = "#html" ]; then
          # telegram-send reads the finished body from a file and posts it with
          # parse_mode=HTML; the marker line is not part of the message.
          body_file=$(mktemp)
          printf '%s' "$body" > "$body_file"
          if ! "$sender" --html-file "$body_file" 6; then
            echo "telegram: delivery failed for $msg" >&2
          fi
          rm -f "$body_file"
        else
          if [ -n "$body" ]; then
            title="$title: $body"
          fi
          if ! printf '%s' "$title" | "$sender" --stdin 6; then
            echo "telegram: delivery failed for $msg" >&2
          fi
        fi
        rm -f -- "$msg"
      done
    '';
  };

  # Renders one rollout report in the two shapes the channels need: the HTML
  # body Telegram parses (a bold title with a status emoji, one bold header per
  # section, bullet lines with the commit hashes in inline code, the failure log
  # in an expandable block quotation) and the compact plain body for ntfy and
  # the desktop toast. Kept as a script file because its escaping has to be
  # right on its own: a commit subject or a log line with <, & or a quote must
  # not break the markup.
  reportScript = pkgs.writeShellApplication {
    name = "nixos-rollout-report";
    runtimeInputs = [
      pkgs.jq # @html escaping for the Bot API parse mode
      pkgs.gnused # the numeric apostrophe entity in esc()
    ];
    text = builtins.readFile ./rollout-report.sh;
  };

  # Regex prefixes, not globs: the same list filters `git diff --name-only`.
  riskyPattern = builtins.concatStringsSep "|" (map (p: "^" + lib.escapeRegex p) cfg.riskyPaths);

  watchScript = pkgs.writeShellApplication {
    name = "nixos-rollout-watch";
    runtimeInputs = [
      config.nix.package # nix build / nix store diff-closures
      pkgs.git # HEAD, branch, status, diff, log
      pkgs.just # the repo's own `just check` gate
      pkgs.bash # `set shell := ["bash", "-cu"]` in the Justfile
      pkgs.curl # ntfy POST
      pkgs.libnotify # notify-send desktop report
      pkgs.util-linux # flock: one watcher at a time
      pkgs.systemd # systemctl: trigger and wait for the rollout
      pkgs.gnugrep # grep -E for the risky-path filter
      pkgs.coreutils # readlink, seq, sleep, tail, cut
      reportScript # renders the plain and HTML report bodies
    ];
    text = ''
      # Test seams (used while developing the watcher, not by the timer):
      # ROLLOUT_WATCH_REPO points it at another checkout, ROLLOUT_WATCH_STATE_DIR
      # at a scratch state dir, ROLLOUT_WATCH_DRY_RUN prints the plan instead of
      # switching.
      repo=''${ROLLOUT_WATCH_REPO:-${escapeShellArg cfg.repo}}
      host=${escapeShellArg config.networking.hostName}
      branch=${escapeShellArg cfg.branch}
      risky_pattern=${escapeShellArg riskyPattern}
      ntfy_url=${escapeShellArg (if cfg.ntfyUrl == null then "" else cfg.ntfyUrl)}
      telegram_inbox=${escapeShellArg (if telegramEnabled then telegramInbox else "")}
      desktop_notify=${if cfg.desktopNotify then "1" else "0"}

      state=''${ROLLOUT_WATCH_STATE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/nixos-rollout-watch}
      mkdir -p "$state"

      log() { printf '%s\n' "$*"; }

      read_state() {
        if [ -f "$state/$1" ]; then
          cat "$state/$1"
        fi
      }

      write_state() {
        printf '%s\n' "$2" > "$state/$1"
      }

      # One watcher at a time: a timer tick that lands while the previous build
      # is still running must not start a second rollout.
      exec 9> "$state/lock"
      if ! flock -n 9; then
        log "another watcher is running; nothing to do"
        exit 0
      fi

      # All three channels are best-effort: a dead ntfy, Telegram (the sender
      # egresses through the user socks proxy) or desktop must not change the
      # rollout outcome. The text is Russian: these messages are read by the
      # human, unlike the repo's docs and comments.
      #
      # notify <kind> <title> <priority> <tags> [<section> <text>]...
      #
      # kind picks the status emoji (applied, blocked, failed-*); the section
      # pairs go to nixos-rollout-report, which renders the plain body for ntfy
      # and the desktop toast and the HTML body for Telegram: "@note" is one
      # unlabelled line, "Журнал" the expandable log, any other name a bold
      # header with bullet lines. ntfy and the toast get the body capped, since
      # both show a summary; Telegram gets all of it, and the sender splits a
      # message only when it exceeds the Bot API limit.
      notify() {
        local kind=$1 title=$2 prio=$3 tags=$4
        shift 4
        local meta
        meta=$(date '+%Y-%m-%d %H:%M %Z')
        local plain html
        plain=$(nixos-rollout-report plain "$kind" "$title" "$meta" "$@")
        html=$(nixos-rollout-report html "$kind" "$title" "$meta" "$@")
        plain=''${plain:0:1500}

        # Test seam: the manual checks in this module's header run the watcher
        # against a scratch repo and must not page a phone.
        if [ -n "''${ROLLOUT_WATCH_NO_NOTIFY:-}" ]; then
          log "notify: suppressed ($title)"
          return 0
        fi

        if [ -n "$ntfy_url" ]; then
          local args=(-fsS -m 10 -X POST -H "Title: $title" -H "Priority: $prio")
          if [ -n "$tags" ]; then
            args+=(-H "Tags: $tags")
          fi
          if ! curl "''${args[@]}" --data-binary "$plain" "$ntfy_url" > /dev/null 2>&1; then
            log "notify: ntfy delivery failed"
          fi
        fi

        if [ "$desktop_notify" = 1 ]; then
          local urgency=normal
          case "$prio" in
            low) urgency=low ;;
            high | urgent) urgency=critical ;;
          esac
          if ! notify-send -a nixos-rollout -u "$urgency" "$title" "$plain" > /dev/null 2>&1; then
            log "notify: no desktop session for notify-send"
          fi
        fi

        if [ -n "$telegram_inbox" ]; then
          publish_telegram "$html"
        fi
      }

      # The bot token is a root-only secret (owner root, mode 0400), so the
      # user-level watcher cannot call telegram-send itself. It drops a message
      # file into a group-writable inbox; the root-owned
      # nixos-rollout-telegram service is started by a path unit and drains it.
      # The file is written under a dot name first (the path unit matches
      # `msg-*`) and renamed, so the drain never sees a half-written message.
      # The first line marks the body as HTML: an emoji or a bold tag would not
      # identify it, and the drain must still accept the older plain shape.
      publish_telegram() {
        local html=$1
        if [ ! -d "$telegram_inbox" ] || [ ! -w "$telegram_inbox" ]; then
          log "notify: telegram inbox unavailable ($telegram_inbox)"
          return 0
        fi
        local stamp tmp
        stamp=$(date +%s%N)-$$
        tmp="$telegram_inbox/.tmp-$stamp"
        printf '#html\n%s\n' "$html" > "$tmp"
        mv "$tmp" "$telegram_inbox/msg-$stamp"
      }

      short() { printf '%s' "''${1:0:8}"; }

      # The report lists at most 12 commits of the range and says how many are
      # left: a notification is a summary, but it must not pretend the range
      # ended where the list does.
      commits_since() {
        local from=$1 to=$2 all total
        if [ -n "$from" ] && git -C "$repo" cat-file -e "$from^{commit}" 2> /dev/null; then
          all=$(git -C "$repo" log --format='%h %s' --reverse "$from..$to" || true)
        else
          all=$(git -C "$repo" log -1 --format='%h %s' "$to" || true)
        fi
        total=$(printf '%s\n' "$all" | grep -c . || true)
        printf '%s\n' "$all" | head -12
        if [ "$total" -gt 12 ]; then
          printf '… ещё %s\n' "$((total - 12))"
        fi
      }

      # Last lines of a check/build log for a failure report: the human needs
      # the failing line, not the rebuild trace. Lines are cut so one long nix
      # error cannot eat the expandable quotation.
      log_tail() { tail -n 12 "$1" 2> /dev/null | cut -c1-200 || true; }

      head_rev=$(git -C "$repo" rev-parse HEAD)
      branch_now=$(git -C "$repo" symbolic-ref --quiet --short HEAD || true)
      current=$(readlink -f /run/current-system)

      prev_head=$(read_state head)
      status=$(read_state status)
      base=$(read_state base)
      prev_current=$(read_state current)

      # The timer fires every two minutes; log the tick only when the commit or
      # the running system moved, or a quiet host files two lines per tick.
      if [ "$head_rev" != "$prev_head" ] || [ "$current" != "$prev_current" ]; then
        log "watch: HEAD=$(short "$head_rev") branch=''${branch_now:-detached} current=$current"
      fi

      record() {
        write_state head "$head_rev"
        write_state status "$1"
      }

      # An activation we did not order — a human `nixos-rebuild switch`, an agent
      # rollout, a rollback — moves the baseline. Rebase quietly on HEAD
      # instead of deploying over it: a rollback is a deliberate act, and the
      # next commit is deployed as usual.
      if [ -n "$prev_current" ] && [ "$current" != "$prev_current" ]; then
        log "external activation: $prev_current -> $current; rebasing on HEAD"
        record ok
        write_state base "$head_rev"
        write_state current "$current"
        exit 0
      fi

      # Same HEAD as last time: nothing to do, and nothing worth a journal
      # line — the state file already records the outcome.
      if [ "$head_rev" = "$prev_head" ] && [ -n "$status" ]; then
        exit 0
      fi

      if [ "$branch_now" != "$branch" ]; then
        log "HEAD is on ''${branch_now:-a detached head}, not '$branch': not deploying"
        exit 0
      fi

      # Untracked files do not reach a git flake's source, so a stray file in
      # the checkout must not stall the watcher for ever (it would, if it
      # counted as dirt): only tracked modifications are uncommitted work.
      if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no)" ]; then
        log "working tree is dirty: not deploying uncommitted work"
        exit 0
      fi

      # Without a valid baseline the risky-path diff is unknown. Checks and a
      # user-owned build are still safe, but activation must fail closed below.
      # If the built bytes equal the running toplevel, they prove that HEAD is
      # already active and provide a safe baseline even after complete state loss.
      baseline_unknown=0
      if [ -z "$base" ] || ! git -C "$repo" cat-file -e "$base^{commit}" 2> /dev/null; then
        baseline_unknown=1
        log "baseline unknown: check/build allowed, activation will be blocked"
      fi

      # Risky paths: a wrong VPN, secret or security-module change can lock the
      # host out, and the watcher must not be the one to apply it. Report once
      # per commit and leave the machine alone.
      changed=""
      if [ "$baseline_unknown" = 0 ]; then
        changed=$(git -C "$repo" diff --name-only "$base..$head_rev")
      fi
      if [ -n "$changed" ]; then
        risky=$(printf '%s\n' "$changed" | grep -E "$risky_pattern" || true)
        if [ -n "$risky" ]; then
          record blocked
          log "blocked: manual-only paths changed:"
          log "$risky"
          notify blocked "$host: выкатка $(short "$head_rev") ждёт ручного switch" high warning \
            "Коммиты" "$(commits_since "$base" "$head_rev")" \
            "Пути под ручным контролем" "$risky" \
            "@note" "Автодеплой систему не тронул. Выкатить: just switch-sudo"
          exit 0
        fi
      fi

      log "gate: just check-fast"
      # The watcher's PATH is deliberately small; nix-fast-build and
      # nix-eval-jobs are in systemPackages but not on it, so add them here.
      if ! ( cd "$repo" && PATH="${pkgs.nix-fast-build}/bin:${pkgs.nix-eval-jobs}/bin:$PATH" just check-fast ) > "$state/check.log" 2>&1; then
        record failed-check
        notify failed-check "$host: выкатка $(short "$head_rev") не прошла just check-fast" high warning \
          "@note" "Проверки упали, система не тронута." \
          "Журнал" "$(log_tail "$state/check.log")"
        exit 1
      fi

      log "build: $repo#nixosConfigurations.$host.config.system.build.toplevel"
      # Share one memoized, parallel evaluation between the build and the
      # agent unit's verification: on a memo hit it is ~30 ms, on a miss the
      # parallel evaluation is ~2.2 s (vs ~4.0 s plain). Realise exactly that
      # derivation and assert the output equals the gate's toplevel.
      PATH="${pkgs.jq}/bin:$PATH"
      # Use the memoized evaluation when available, but do not require it:
      # the security-regressions VM uses a baseline checkout without
      # scripts/dev/nixos-eval-gate.sh, and there the plain flake build is the
      # only correct path. do_build takes the command as arguments and runs it
      # with proper quoting ("$@"), avoiding both Nix interpolation issues and
      # Avoids Nix interpolation issues and the array-expansion warnings.
      do_build() {
        if ! "$@" > "$state/build.log" 2>&1; then
          record failed-build
          notify failed-build "$host: выкатка $(short "$head_rev") не собралась" high warning \
            "@note" "Сборка упала, система не тронута." \
            "Журнал" "$(log_tail "$state/build.log")"
          exit 1
        fi
      }
      # Pin the substituter list for the build: without it the client inherits
      # the installer's dead `install.determinate.systems` from /etc/nix/nix.conf
      # and every missing path pays a stalled lookup. The user config in
      # modules/user/nix-maid/sys/nix.nix normally pins it too; this flag keeps
      # the watcher correct before that config is installed and on a scratch
      # checkout.
      if [ -x "$repo/scripts/dev/nixos-eval-gate.sh" ]; then
        if ! json=$(bash "$repo/scripts/dev/nixos-eval-gate.sh" --drv --json 2> "$state/build.log") ||
          ! drv=$(jq -r '.drvPath' <<<"$json" 2>> "$state/build.log") ||
          ! expected=$(jq -r '.toplevel' <<<"$json" 2>> "$state/build.log"); then
          record failed-build
          notify failed-build "$host: выкатка $(short "$head_rev") не собралась" high warning \
            "@note" "Оценка toplevel или разбор её JSON упали, система не тронута." \
            "Журнал" "$(log_tail "$state/build.log")"
          exit 1
        fi
        do_build nix build "$drv^*" --out-link "$state/toplevel" \
          --option substituters https://cache.nixos.org/
      else
        expected=""
        do_build nix build "$repo#nixosConfigurations.$host.config.system.build.toplevel" \
          --out-link "$state/toplevel" \
          --option substituters https://cache.nixos.org/
      fi
      built=$(readlink -f "$state/toplevel")
      if [ -n "$expected" ] && [ "$built" != "$expected" ]; then
        echo "build-toplevel: realised $built, expected $expected" >&2
        record failed-build
        notify failed-build "$host: выкатка $(short "$head_rev") не собралась" high warning \
          "@note" "Сборка не совпала с ожидаемым toplevel, система не тронута." \
          "Журнал" "$(log_tail "$state/build.log")"
        exit 1
      fi

      if [ "$built" = "$current" ]; then
        record ok
        write_state base "$head_rev"
        write_state current "$current"
        log "the running system already is $built; nothing to deploy"
        exit 0
      fi

      # A different build cannot be activated without a known baseline: any
      # unreviewed risky change in HEAD would otherwise ride the next rollout.
      # Record the current path so a real manual switch is observed even when
      # the state directory was lost completely.
      if [ "$baseline_unknown" = 1 ]; then
        record blocked
        write_state current "$current"
        log "blocked: no valid deployment baseline and the built toplevel differs"
        notify blocked "$host: выкатка $(short "$head_rev") ждёт ручного switch" high warning \
          "@note" "Проверки и сборка завершены, но без baseline автодеплой запрещён. Выполните just switch-sudo."
        exit 0
      fi

      if [ -n "''${ROLLOUT_WATCH_DRY_RUN:-}" ]; then
        log "dry run: would activate $built (current $current)"
        exit 0
      fi

      if systemctl is-active --quiet nixos-agent-rollout-work.service; then
        log "another rollout is in flight; leaving this commit to the next tick"
        exit 0
      fi

      mkdir -p "$repo/.agent"
      printf '%s\n' "$built" > "$repo/.agent/switch-request"

      # nixos-agent-rollout is the constant unit file; the legacy name is what a
      # running generation still knows until the bootstrap block is dropped.
      unit=nixos-agent-rollout.service
      if ! systemctl cat nixos-agent-rollout.service > /dev/null 2>&1; then
        unit=nixos-agent-switch.service
      fi

      started=$SECONDS
      if ! systemctl start "$unit"; then
        rm -f "$repo/.agent/switch-request"
        record failed-activate
        notify failed-start "$host: активация $(short "$head_rev") не запустилась" high warning \
          "@note" "nixos-agent-rollout не стартовал; система на прежнем поколении."
        exit 1
      fi

      # The launch unit detaches the real work into nixos-agent-rollout-work (a
      # Type=oneshot kept running would deadlock the activation that starts it).
      # Give it a moment to appear, then wait for it to finish.
      for _ in $(seq 1 15); do
        if systemctl is-active --quiet nixos-agent-rollout-work.service; then
          break
        fi
        if [ ! -f "$repo/.agent/switch-request" ]; then
          break
        fi
        sleep 1
      done

      waited=0
      while systemctl is-active --quiet nixos-agent-rollout-work.service; do
        if [ "$waited" -ge 1800 ]; then
          log "timed out waiting for the rollout worker"
          break
        fi
        sleep 2
        waited=$((waited + 2))
      done

      elapsed=$((SECONDS - started))
      new_current=$(readlink -f /run/current-system)

      if [ "$new_current" = "$built" ]; then
        record ok
        write_state base "$head_rev"
        write_state current "$new_current"

        # Every changed package, up to 12 lines, then the count that is left:
        # the diff of a full system rebuild is a page long, and the report is a
        # summary. The list is not silently cut.
        changes_all=$(nix store diff-closures "$current" "$built" 2> /dev/null || true)
        changes=$(printf '%s\n' "$changes_all" | head -12)
        changes_total=$(printf '%s\n' "$changes_all" | grep -c . || true)
        if [ "$changes_total" -gt 12 ]; then
          changes+=$'\n'"… ещё $((changes_total - 12))"
        fi
        note="''${elapsed}s"
        if [ "$(readlink -f "$current/kernel")" != "$(readlink -f "$built/kernel")" ] ||
          [ "$(readlink -f "$current/initrd")" != "$(readlink -f "$built/initrd")" ]; then
          note+=$'\n'"Ядро или initrd сменились: нужна перезагрузка."
        fi
        log "activated $built in ''${elapsed}s"
        notify applied "$host: выкатка $(short "$head_rev") применена" default white_check_mark \
          "Коммиты" "$(commits_since "$base" "$head_rev")" \
          "Изменения" "''${changes:-нет}" \
          "@note" "$note"
        exit 0
      fi

      if [ "$new_current" != "$current" ]; then
        # The machine moved somewhere else while we waited (a concurrent
        # rollout won, or a human switched). Do not fight it.
        log "the machine moved to $new_current during the rollout; rebasing on HEAD"
        record ok
        write_state base "$head_rev"
        write_state current "$new_current"
        exit 0
      fi

      rm -f "$repo/.agent/switch-request"
      record failed-activate
      log "activation failed; the system stayed at $current"
      notify failed-activate "$host: активация $(short "$head_rev") упала" urgent warning \
        "@note" "Система осталась на прежнем поколении. Журнал: journalctl -u nixos-agent-rollout-work -n 40" \
        "@note" "Откат при сдвинутом профиле: sudo nix-env -p /nix/var/nix/profiles/system --switch-generation N, затем sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch"
      exit 1
    '';
  };
in
mkIf cfg.enable ({
  # ARCH-002: the root consumer and the manual recipe still hardcode
  # /etc/nixos/.agent/switch-request. Keep the watcher and bump checkout options
  # aligned with that boundary until producer and consumer share one option.
  assertions = [
    {
      assertion = cfg.repo == "/etc/nixos";
      message = "features.system.rolloutWatch.repo must be /etc/nixos until the root agent-switch consumer and Justfile share the option.";
    }
    {
      assertion =
        !config.features.system.flakeBump.enable || config.features.system.flakeBump.repo == cfg.repo;
      message = "features.system.flakeBump.repo must equal features.system.rolloutWatch.repo so the bump commit reaches the watcher.";
    }
  ];

  systemd.user.services.nixos-rollout-watch = {
    description = "Deploy committed ${config.networking.hostName} changes via nixos-agent-rollout";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = getExe watchScript;
      # A build plus activation takes minutes; the 90 s oneshot default is wrong.
      TimeoutStartSec = "infinity";
      # The watcher only reports: a failed tick is recorded in the state dir and
      # the journal, and the next commit retries. Restarting it would only
      # re-run the same failing gate.
      Restart = "no";
    };
  };

  systemd.user.timers.nixos-rollout-watch = {
    description = "Timer: deploy new /etc/nixos commits";
    timerConfig = {
      OnCalendar = cfg.interval;
      # No catch-up runs: the state file already says what was deployed, and a
      # burst of missed ticks at login buys nothing.
      Persistent = false;
      Unit = "nixos-rollout-watch.service";
    };
    wantedBy = [ "timers.target" ];
  };
  # Telegram queue: only when a sender is configured. mkIf, not
  # `optionalAttrs` — the latter forces cfg.telegramSender while the module's
  # config attrset is being built, which recurses through the host's
  # `lib.mkIf config.trantor.telegram.enable config.trantor.telegram.sender`.
  #
  # The inbox is the only interface between the user-level watcher and the
  # root-level sender: group-writable by the desktop user, nothing else.
  systemd.tmpfiles.rules = mkIf telegramEnabled [
    "d /var/lib/nixos-rollout-telegram 0750 root ${telegramGroup} - -"
    "d ${telegramInbox} 0770 root ${telegramGroup} - -"
  ];

  systemd.services.nixos-rollout-telegram = mkIf telegramEnabled {
    description = "Send queued rollout reports to Telegram";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = getExe telegramDrain;
      # A failed delivery is logged and dropped; retrying a dead proxy would
      # only block the next report behind a stuck unit.
      Restart = "no";
    };
  };

  systemd.paths.nixos-rollout-telegram = mkIf telegramEnabled {
    description = "Start the Telegram drain when a rollout report is queued";
    pathConfig.PathExistsGlob = "${telegramInbox}/msg-*";
    wantedBy = [ "paths.target" ];
  };
})
