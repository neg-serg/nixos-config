# Yandex Browser in an isolated bubblewrap sandbox.
#
# nixpkgs dropped yandex-browser in 2025; the recipe comes from the pinned
# github:miuirussia/yandex-browser.nix flake and is built on demand. The
# launcher keeps a separate profile under ~/.local/share/yandex-browser-sandbox
# and exposes only Wayland/PipeWire, /dev/dri, read-only /nix/store, /etc and
# /sys: no host home, X11, DBus, keyrings or agent sockets. Wayland only.
# URL arguments are forwarded into the running sandbox so Chromium's singleton
# socket in the private /tmp is reachable and no second browser shares the
# profile.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  guiEnabled = config.lib.neg.enabled "gui";
  enabled = guiEnabled && config.lib.neg.enabled "web.yandexBrowser";

  nix = config.nix.package;
  bwrap = lib.getExe' pkgs.bubblewrap "bwrap";
  nsenter = lib.getExe' pkgs.util-linux "nsenter";
  envBin = lib.getExe' pkgs.coreutils "env";
  appRoot = "${config.lib.neg.homeDir}/.local/state/nix-apps";

  yandexBrowser = pkgs.writeShellApplication {
    name = "yandex-browser";
    runtimeInputs = [
      pkgs.bubblewrap # filesystem/user-namespace sandbox around the browser
      pkgs.coreutils # mkdir, rm, id, basename, dirname, cat
      pkgs.util-linux # nsenter into the running sandbox for URL forwarding
      nix # on-demand flake build and GC-root registration
    ];
    text = ''
      set -euo pipefail

      app_root="$HOME/.local/state/nix-apps/yandex-browser"
      if [ ! -e "$app_root" ]; then
        mkdir -p "$(dirname "$app_root")"
        rm -f "$app_root"
        out=$(${nix}/bin/nix build --no-link --print-out-paths "git+file:///etc/nixos#yandex-browser" |
          while IFS= read -r candidate; do
            if [ -x "$candidate/bin/yandex-browser-stable" ]; then
              printf '%s\n' "$candidate"
              break
            fi
          done)
        if [ -z "''${out:-}" ]; then
          echo "yandex-browser: flake attr #yandex-browser has no bin/yandex-browser-stable" >&2
          exit 1
        fi
        ${nix}/bin/nix-store --add-root "$app_root" --indirect --realise "$out" >/dev/null
      fi
      browser="$(readlink -f "$app_root")/bin/yandex-browser-stable"

      uid=$(id -u)
      user_name=$(id -un)
      sandbox_root="$HOME/.local/share/yandex-browser-sandbox"
      sandbox_home="$sandbox_root/home"
      mkdir -p "$sandbox_home/Downloads"
      chmod 700 "$sandbox_root" "$sandbox_home"

      xdg_runtime="''${XDG_RUNTIME_DIR:-/run/user/$uid}"
      wayland="''${WAYLAND_DISPLAY:-}"
      if [ -z "$wayland" ]; then
        echo "yandex-browser: Wayland session required (WAYLAND_DISPLAY is unset)" >&2
        exit 1
      fi
      case "$wayland" in
        /*) wayland_src="$wayland" ;;
        *) wayland_src="$xdg_runtime/$wayland" ;;
      esac
      wayland_name=$(basename "$wayland_src")
      system_path=$(readlink -f /run/current-system)
      pulse_cookie="''${XDG_CONFIG_HOME:-$HOME/.config}/pulse/cookie"

      binds=(
        --ro-bind /nix/store /nix/store
        --ro-bind /etc /etc
        --ro-bind /sys /sys
        --proc /proc
        --dev /dev
        --dev-bind-try /dev/dri /dev/dri
        --tmpfs /dev/shm
        --tmpfs /tmp
        --tmpfs /run
        --dir /var
        --symlink /run /var/run
        --ro-bind-try "$system_path" /run/current-system
        --ro-bind-try /run/opengl-driver /run/opengl-driver
        --ro-bind-try /run/systemd/resolve /run/systemd/resolve
        --ro-bind-try /var/cache/fontconfig /var/cache/fontconfig
        --tmpfs /home
        --bind "$sandbox_home" "/home/$user_name"
        --perms 0700 --dir "/run/user/$uid"
        --bind-try "$wayland_src" "/run/user/$uid/$wayland_name"
        --bind-try "$wayland_src.lock" "/run/user/$uid/$wayland_name.lock"
        --bind-try "$xdg_runtime/pipewire-0" "/run/user/$uid/pipewire-0"
        --bind-try "$xdg_runtime/pipewire-0.lock" "/run/user/$uid/pipewire-0.lock"
        --bind-try "$xdg_runtime/pipewire-0-manager" "/run/user/$uid/pipewire-0-manager"
        --bind-try "$xdg_runtime/pipewire-0-manager.lock" "/run/user/$uid/pipewire-0-manager.lock"
        --bind-try "$xdg_runtime/pulse" "/run/user/$uid/pulse"
      )
      env_pairs=(
        "HOME=/home/$user_name"
        "USER=$user_name"
        "LOGNAME=$user_name"
        SHELL=/bin/bash
        PATH=/run/current-system/sw/bin
        "LANG=''${LANG:-en_US.UTF-8}"
        LOCALE_ARCHIVE=/run/current-system/sw/lib/locale/locale-archive
        "XDG_RUNTIME_DIR=/run/user/$uid"
        "WAYLAND_DISPLAY=$wayland_name"
        XDG_SESSION_TYPE=wayland
        XDG_CURRENT_DESKTOP=Hyprland
        XDG_SESSION_DESKTOP=Hyprland
        XDG_CONFIG_DIRS=/etc/xdg
        XDG_DATA_DIRS=/run/current-system/sw/share
        GSETTINGS_SCHEMA_DIR=/run/current-system/sw/share/glib-2.0/schemas
        NIXOS_OZONE_WL=1
        TZDIR=/etc/zoneinfo
      )
      if [ -r "$pulse_cookie" ]; then
        binds+=(--ro-bind "$pulse_cookie" /run/yandex-pulse-cookie)
        env_pairs+=(PULSE_COOKIE=/run/yandex-pulse-cookie)
      fi
      for name in HTTPS_PROXY HTTP_PROXY ALL_PROXY NO_PROXY https_proxy http_proxy all_proxy no_proxy; do
        value="''${!name-}"
        if [ -n "$value" ]; then
          env_pairs+=("$name=$value")
        fi
      done
      env_args=()
      for pair in "''${env_pairs[@]}"; do
        env_args+=(--setenv "''${pair%%=*}" "''${pair#*=}")
      done

      # Chromium's singleton socket lives in the sandbox /tmp and the lock is
      # named after the PID-namespace PID (always 2), so another sandbox
      # cannot reach it. Enter the running sandbox's namespaces and run
      # Chromium there: it sees the lock and forwards the URL to the existing
      # window. The pid file is the fast path; the scan handles instances
      # started before the pid file existed.
      sandbox_child() {
        local pid child proc arg
        if [ -r "$sandbox_root/instance.pid" ]; then
          read -r pid < "$sandbox_root/instance.pid" || pid=""
          if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null &&
            [ -r "/proc/$pid/task/$pid/children" ]; then
            read -r child _ < "/proc/$pid/task/$pid/children" || true
            if [ -n "$child" ] && [ -e "/proc/$child/ns/user" ]; then
              printf '%s\n' "$child"
              return 0
            fi
          fi
        fi
        for proc in /proc/[0-9]*; do
          [ -r "$proc/cmdline" ] || continue
          while IFS= read -r -d "" arg; do
            if [ "$arg" = "$sandbox_home" ]; then
              pid="''${proc#/proc/}"
              if [ -r "/proc/$pid/task/$pid/children" ]; then
                read -r child _ < "/proc/$pid/task/$pid/children" || true
                if [ -n "$child" ] && [ -e "/proc/$child/ns/user" ]; then
                  printf '%s\n' "$child"
                  return 0
                fi
              fi
              break
            fi
          done < "$proc/cmdline"
        done
        return 1
      }
      if child=$(sandbox_child); then
        exec "${nsenter}" --target "$child" \
          --user --preserve-credentials \
          --mount --uts --ipc --pid --cgroup \
          -- "${envBin}" -i "''${env_pairs[@]}" "$browser" "$@"
      fi
      printf '%s\n' "$$" > "$sandbox_root/instance.pid"

      exec "${bwrap}" \
        --die-with-parent \
        --new-session \
        --unshare-user \
        --unshare-pid \
        --unshare-ipc \
        --unshare-uts \
        --unshare-cgroup-try \
        --hostname yandex-browser \
        "''${binds[@]}" \
        --clearenv \
        "''${env_args[@]}" \
        "$browser" "$@"
    '';
  };
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      yandexBrowser
      (pkgs.makeDesktopItem {
        name = "yandex-browser";
        desktopName = "Yandex Browser";
        genericName = "Web Browser";
        comment = "Yandex Browser (isolated bubblewrap sandbox)";
        exec = "yandex-browser %U";
        icon = "${appRoot}/yandex-browser/share/icons/hicolor/256x256/apps/yandex-browser.png";
        categories = [
          "Network"
          "WebBrowser"
        ];
        mimeTypes = [
          "application/pdf"
          "application/xhtml+xml"
          "application/xhtml_xml"
          "application/xml"
          "image/gif"
          "image/jpeg"
          "image/png"
          "image/webp"
          "text/html"
          "text/xml"
          "x-scheme-handler/http"
          "x-scheme-handler/https"
        ];
        startupWMClass = "Yandex-browser";
      })
    ];
  };
}
