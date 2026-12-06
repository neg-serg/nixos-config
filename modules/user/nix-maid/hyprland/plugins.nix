# Setup helpers for the Hyprland plugin stack: one `*-setup` binary per plugin
# plus `hypr-expo`, the on-demand entry point for the workspace overview. They
# are exported for `main.nix`, which installs them, replaces the `@*_setup@`
# placeholders in `hyprland.lua` and backs the `hyprcapture` unit with one.
# Design notes and upstream links: `./README.md`.
{
  pkgs,
  lib,
  config,
}:
let
  # Login-transition load race, shared by every setup helper that polls: a plugin
  # load issued while the compositor is still busy (the config reload after
  # greetd, or a manual `hyprctl reload`) does not always stick, so the helpers
  # re-check `hyprctl plugin list` instead of trusting the first load. One knob on
  # purpose — hy3, hymission and hyprcapture observed the same ~5 s window,
  # and widening it must not mean editing their scripts.
  pluginLoadAttempts = 20;
  pluginLoadDelay = "0.25";
  pluginLoadFor = import ./plugin-load.nix {
    attempts = pluginLoadAttempts;
    delay = pluginLoadDelay;
  };
  hy3Load = pluginLoadFor "^Plugin hy3 ";
  hymissionLoad = pluginLoadFor "^Plugin hymission ";
  hyprcaptureLoad = pluginLoadFor "HyprCapture";

  # hy3 (i3-style manual tiling): it cannot be dlopen'd while hyprland.lua is
  # parsed, so the session-start hook loads it; the layout name lives in
  # hyprland.lua (`general:layout = "hy3"`), and until it registers the
  # compositor falls back to dwindle, then re-tiles every workspace. Idempotent,
  # polls `hyprctl plugin list` for ~5 s, re-runnable as `hy3-setup`. hyprspace
  # stays dropped: its CCompositor/monitor API no longer matches the compositor.
  hy3Setup = pkgs.writeShellScriptBin "hy3-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
    plugin=${pkgs.hyprlandPlugins.hy3}/lib/libhy3.so

    exec >> "''${XDG_RUNTIME_DIR:-/tmp}/hy3-setup.log" 2>&1
    echo "--- $(date '+%F %T') hy3-setup"

    ${hy3Load.check}
    ${hy3Load.retry}
  '';

  # HyprExpo: `hypr-expo` is the single entry point for the panel capsule, its
  # IPC and SUPER+grave. Evaluating an unregistered plugin namespace answers "ok"
  # and does nothing, so `toggle` loads and configures the plugin itself;
  # `select` (the left button) never loads it and is a no-op while the overview
  # is closed. hyprexpo-setup is a `push` wrapper. Both use `hyprctl eval`, not a
  # dispatch: the plugin is dlopen'd after hyprland.lua is parsed.
  hyprExpoLua = pkgs.writeText "hyprexpo.lua" (
    builtins.readFile (config.lib.neg.path "files/gui/hypr/hyprexpo.lua")
  );
  hyprExpo = pkgs.writeShellScriptBin "hypr-expo" ''
        set -u
        hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
        plugin=${pkgs.hyprlandPlugins.hyprexpo}/lib/libhyprexpo.so

        plugin_loaded() {
          "$hyprctl_bin" plugin list 2> /dev/null | grep -q "^Plugin hyprexpo "
        }

        # hyprctl eval takes the code as one argument and reads a leading "--" (Lua
        # comment) as a flag, hence the leading newline.
        push_config() {
          "$hyprctl_bin" eval "
        $(cat ${hyprExpoLua})" || true
        }

        case "''${1:-toggle}" in
          toggle)
            # One physical click can arrive as two toggles (the capsule activates on
            # press while its row also emits a tap): the overview then starts its entry
            # animation and closes again in the same instant — "it starts and stops
            # immediately". Swallow a second toggle that lands within 250 ms of the
            # previous one; that covers the click, the panel IPC entry point and the
            # compositor bind alike, since all three go through this script.
            stamp="''${XDG_RUNTIME_DIR:-/tmp}/hypr-expo-last-toggle"
            now_ms=$(date +%s%3N)
            # Who called us and when: the panel capsule, the IPC handler and the
            # compositor bind all end up here, and the reported symptom ("it opens and
            # comes back on its own") is exactly what a second toggle a few hundred
            # milliseconds later looks like. Without this line the log cannot tell the
            # two clicks of one gesture from two deliberate ones.
            caller=$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2> /dev/null || echo '?')
            printf '%s toggle caller=%s\n' "$(date +%T.%3N)" "''${caller:-?}" >> /tmp/hypr-expo-toggle.log 2> /dev/null || true
            if [ -r "$stamp" ]; then
              prev_ms=$(cat "$stamp" 2> /dev/null || echo 0)
              # 600 ms, not 250: the log showed one capsule click can arrive as two toggles
              # (and the gap can be a few hundred milliseconds), so the window is a cheap
              # safety margin. It is not the fix for the "opens and comes right back"
              # report — that one came from the plugin's own mouse hook and is patched in
              # hyprexpo-click-swallow.patch; the log line above is what told the two apart.
              if [ "$((now_ms - prev_ms))" -lt 600 ]; then
                printf '%s toggle swallowed (%s ms after the previous one)\n' "$(date +%T.%3N)" "$((now_ms - prev_ms))" >> /tmp/hypr-expo-toggle.log 2> /dev/null || true
                exit 0
              fi
            fi
            printf '%s' "$now_ms" > "$stamp"

            # A missing plugin is loaded and configured here instead of being reported
            # as a successful toggle: without the load the eval below is a no-op.
            if ! plugin_loaded; then
              "$hyprctl_bin" plugin load "$plugin" > /dev/null 2>&1 || exit 1
            fi
            # ...and the config is pushed on *every* toggle, not only after a load.
            # This helper is the only thing that configures the plugin, so a
            # re-initialised plugin (compositor reload, a build swapped in) would
            # otherwise render with its defaults. One eval of hyprexpo.lua is
            # cheap enough per click.
            push_config
            "$hyprctl_bin" eval 'hl.plugin.hyprexpo.expo("toggle")'
            ;;
          push)
            # Session start and live re-configuration: load (the load of an already
            # loaded plugin fails, that is fine), then push the keys even when the
            # plugin was already there, so an edited hyprexpo.lua takes effect.
            "$hyprctl_bin" plugin load "$plugin" > /dev/null 2>&1 || true
            push_config
            ;;
          select)
            # Bound to the left button in hyprland.lua: the fork does not read
            # mouse buttons itself, it only inspects the pointer when this action
            # is invoked. No plugin load here — a plain click must not pull the
            # plugin in, and the action is a no-op while the overview is closed.

            # A click on the bar belongs to the shell (the capsule toggles the
            # overview); a tile under the bar is not what the pointer aims at.
            # The click that *opened* the overview returns as a select
            # milliseconds later, so the toggle stamp below swallows it.
            stamp="''${XDG_RUNTIME_DIR:-/tmp}/hypr-expo-last-toggle"
            now_ms=$(date +%s%3N)
            prev_ms=$(cat "$stamp" 2> /dev/null || echo 0)
            if [ "$((now_ms - prev_ms))" -lt 350 ]; then
              printf '%s select swallowed (toggle %s ms ago)\n' "$(date +%T)" "$((now_ms - prev_ms))" >> /tmp/hypr-expo-select.log 2> /dev/null || true
              exit 0
            fi
            cursor_xy="$("$hyprctl_bin" cursorpos 2> /dev/null | tr -d ' ')"
            cursor_x="''${cursor_xy%%,*}"
            cursor_y="''${cursor_xy##*,}"
            # Panel band, in the compositor's own logical coordinates. The old test
            # compared cursorpos (LOGICAL: 1080 tall here) against hyprctl monitors
            # .height (PHYSICAL: 2160) and therefore never fired — the capsule click
            # kept selecting the tile under the bar. Take the shell's layer box
            # instead: it is logical and correct for a top or a bottom bar.

            # The shell puts every surface under one namespace ("pleamar") and the
            # overlay levels carry full-screen pleamar layers (drawers, hit-test
            # surfaces), so the namespace alone would mark every cursor position as
            # "inside the bar". The bar lives on the top level (2), where it is the
            # only pleamar layer — match that, not the retired `qs-*` namespace.
            panel_boxes="$("$hyprctl_bin" -j layers 2> /dev/null | python3 -c '
    import json, sys
    try:
        data = json.load(sys.stdin)
    except Exception:
        sys.exit(0)
    for monitor in (data.values() if isinstance(data, dict) else []):
        for level_id, layers in (monitor.get("levels") or {}).items():
            if level_id != "2":
                continue
            for layer in layers:
                if (layer.get("namespace") or "") == "pleamar":
                    print(layer["x"], layer["y"], layer["x"] + layer["w"], layer["y"] + layer["h"])
    ' 2> /dev/null || true)"
            printf '%s select cursor=%s,%s panels=[%s]\n' "$(date +%T)" "''${cursor_x:-?}" "''${cursor_y:-?}" "$(printf '%s' "$panel_boxes" | tr '\n' ';')" >> /tmp/hypr-expo-select.log 2> /dev/null || true
            in_panel=0
            if [ -n "''${cursor_x:-}" ] && [ -n "''${cursor_y:-}" ]; then
              while read -r x0 y0 x1 y1; do
                [ -n "''${x0:-}" ] || continue
                if [ "$cursor_x" -ge "$x0" ] && [ "$cursor_x" -le "$x1" ] && [ "$cursor_y" -ge "$y0" ] && [ "$cursor_y" -le "$y1" ]; then
                  in_panel=1
                  break
                fi
              done <<< "$panel_boxes"
            fi
            # Safety net for the case where the layer query came back empty: the bar is
            # 25 logical pixels tall on a 1080-tall screen, so anything inside the last
            # 40 logical pixels belongs to the shell. Derive that from physical height
            # and scale when the boxes are missing.
            if [ "$in_panel" -eq 0 ] && [ -z "$panel_boxes" ] && [ -n "''${cursor_y:-}" ]; then
              monitor_logical_h="$("$hyprctl_bin" -j monitors 2> /dev/null | python3 -c '
    import json, sys
    try:
        monitors = json.load(sys.stdin)
    except Exception:
        sys.exit(0)
    if monitors:
        scale = monitors[0].get("scale") or 1
        print(int(monitors[0]["height"] / scale))
    ' 2> /dev/null || true)"
              if [ -n "$monitor_logical_h" ] && [ "$cursor_y" -ge "$((monitor_logical_h - 40))" ]; then
                in_panel=1
              fi
            fi
            if [ "$in_panel" -eq 1 ]; then
              # Bar zone: never pick a tile here. The click belongs to the shell (the
              # workspace capsule toggles the overview); the plugin stays out of it.
              exit 0
            fi
            "$hyprctl_bin" eval 'hl.plugin.hyprexpo.expo("select")'
            ;;
          *)
            echo "usage: hypr-expo [toggle|push|select]" >&2
            exit 2
            ;;
        esac
  '';
  hyprexpoSetup = pkgs.writeShellScriptBin "hyprexpo-setup" ''
    exec ${hyprExpo}/bin/hypr-expo push
  '';

  # HyprWindowShade: same load-then-push pattern as hyprexpo. Its actions
  # are only surfaced through hl.plugin.HyprWindowShade.* after the .so is loaded,
  # so the rules in files/gui/hypr/hyprwindowshade.lua are pushed with hyprctl eval.
  hyprwindowshadeSetup = pkgs.writeShellScriptBin "hyprwindowshade-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}

    # Already loaded (e.g. the hook re-ran) → the load fails, that is fine
    "$hyprctl_bin" plugin load ${pkgs.hyprlandPlugins.hyprwindowshade}/lib/libHyprWindowShade.so || true

    # hyprctl eval takes the code as one argument and reads a leading "--" (Lua
    # comment) as a flag, hence the leading newline.
    "$hyprctl_bin" eval "
    $(cat ${pkgs.writeText "hyprwindowshade.lua" (builtins.readFile (config.lib.neg.path "files/gui/hypr/hyprwindowshade.lua"))})" || true
  '';

  # Hyprwinwrap: same load-then-push pattern as hyprexpo. Its Lua API
  # (hl.plugin.hyprwinwrap.window/focus) only exists once the .so is loaded, so
  # the background-window declarations in files/gui/hypr/hyprwinwrap.lua are
  # pushed with hyprctl eval. Re-runnable in a live session (`hyprwinwrap-setup`):
  # the load of an already loaded plugin fails harmlessly and the declarations
  # are re-applied to a running compositor.
  hyprwinwrapSetup = pkgs.writeShellScriptBin "hyprwinwrap-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}

    # Already loaded (e.g. the hook re-ran) → the load fails, that is fine
    "$hyprctl_bin" plugin load ${pkgs.hyprlandPlugins.hyprwinwrap}/lib/libhyprwinwrap.so || true

    # hyprctl eval takes the code as one argument and reads a leading "--" (Lua
    # comment) as a flag, hence the leading newline.
    "$hyprctl_bin" eval "
    $(cat ${pkgs.writeText "hyprwinwrap.lua" (builtins.readFile (config.lib.neg.path "files/gui/hypr/hyprwinwrap.lua"))})" || true
  '';

  # GloView: same load-then-push pattern as hyprexpo. It is passive
  # (nothing is painted until a dispatcher asks for it), so loading it while the
  # login layer is up is harmless. Its dispatchers (gloview:toggle/open/close,
  # gloview:next/prev, gloview:allworkspaces) and the gloview.* config helpers
  # only exist once the .so is loaded. Re-runnable in a live session
  # (`gloview-setup`); the load of an already loaded plugin fails harmlessly.
  gloviewSetup = pkgs.writeShellScriptBin "gloview-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
    plugin=${pkgs.hyprlandPlugins.gloview}/lib/gloview.so

    # Already loaded (e.g. the hook re-ran) → the load fails, that is fine
    "$hyprctl_bin" plugin load "$plugin" || true
  '';

  # Hymission (Mission-Control overview): load-then-push plus the load retry.
  # PLUGIN_INIT registers plugin.hymission.* keys, the Lua factories and asks for
  # a config reload, so none of that exists while hyprland.lua is parsed:
  # files/gui/hypr/hymission.lua is pushed after the load, and the binds are lazy
  # closures. Re-runnable as `hymission-setup`, also the way to re-apply the
  # settings after a compositor reload, which resets the plugin config.
  hymissionSetup = pkgs.writeShellScriptBin "hymission-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
    plugin=${pkgs.hyprlandPlugins.hymission}/lib/libhymission.so

    exec >> "''${XDG_RUNTIME_DIR:-/tmp}/hymission-setup.log" 2>&1
    echo "--- $(date '+%F %T') hymission-setup"

    ${hymissionLoad.check}
    ${hymissionLoad.retry}

    # hyprctl eval takes the code as one argument and reads a leading "--"
    # (Lua comment) as a flag, hence the leading newline.
    "$hyprctl_bin" eval "
    $(cat ${pkgs.writeText "hymission.lua" (builtins.readFile (config.lib.neg.path "files/gui/hypr/hymission.lua"))})"
  '';

  # HyprCapture (screenshots/recording): loaded with the session target (the user
  # unit below), not from hyprland.lua. Its PLUGIN_INIT calls reloadConfig() to
  # register the plugin.hyprcapture.* keys, and a load mid-parse would re-enter
  # the config parser; the binds are lazy functions. Re-runnable as
  # `hyprcapture-setup`; a duplicate load fails harmlessly.
  hyprcaptureLua = pkgs.writeText "hyprcapture.lua" (
    builtins.readFile (config.lib.neg.path "files/gui/hypr/hyprcapture.lua")
  );
  hyprcaptureSetup = pkgs.writeShellScriptBin "hyprcapture-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
    root="$HOME/.local/state/nix-apps/hyprcapture"
    settingsFile=${hyprcaptureLua}
    stamp="''${XDG_RUNTIME_DIR:-/tmp}/hyprcapture-setup.stamp"

    exec >> "''${XDG_RUNTIME_DIR:-/tmp}/hyprcapture-setup.log" 2>&1
    echo "--- $(date '+%F %T') hyprcapture-setup"

    ${hyprcaptureLoad.check}

    # Cheap no-op for an unchanged activation: the plugin is loaded, the built
    # pin has not moved, the compositor is the same and the settings file is
    # unchanged. This skips both the `nix build` that re-resolves the pin and
    # the config re-push, so an unrelated switch no longer costs an eval or a
    # compositor redraw. A compositor restart (plugin not loaded), a new
    # compositor version, a moved pin or edited settings all force a full run.
    current="$(readlink -f "$root" 2>/dev/null):$settingsFile:$("$hyprctl_bin" version 2>/dev/null | head -n 1)"
    if loaded && [ -n "$(readlink -f "$root" 2>/dev/null)" ] && [ "$(cat "$stamp" 2>/dev/null || true)" = "$current" ]; then
      echo "unchanged, skipping"
      exit 0
    fi

    # The plugin is not in the system closure: the on-demand root below pins the
    # flake attr, and the retry loop polls `hyprctl plugin list`, so the build
    # happens inside the load-retry window. The plugin dlopen's aquamarine/
    # hyprutils from its own closure, so a pin built against an older compositor
    # corrupts the running one (2026-11-24: a 0.15.1 plugin loaded into 0.16.0
    # destroyed the CBackend). Resolve the attr on every load.
    mkdir -p "$(dirname "$root")"
    out=$(${config.nix.package}/bin/nix build --no-link --print-out-paths "git+file:///etc/nixos#hyprcapture" |
      while IFS= read -r candidate; do
        if [ -x "$candidate/bin/hyprcapture-ui" ]; then
          printf '%s\n' "$candidate"
          break
        fi
      done)
    if [ -n "$out" ] && [ "$(readlink -f "$root" 2>/dev/null)" != "$out" ]; then
      rm -f "$root"
      ${config.nix.package}/bin/nix-store --add-root "$root" --indirect --realise "$out" >/dev/null
    fi
    plugin="$root/lib/libhyprcapture.so"

    # The stub package (plugin not ported to the running Hyprland) has no .so:
    # skip cleanly instead of polling for it and failing the unit.
    if [ ! -e "$plugin" ]; then
      echo "not ported to this Hyprland, skipping"
      exit 0
    fi

    ${hyprcaptureLoad.retry}

    # hyprctl eval takes the code as one argument and reads a leading "--" (Lua
    # comment) as a flag, hence the leading newline. The settings file cannot
    # be part of hyprland.lua: the plugin registers its config keys only in
    # PLUGIN_INIT.
    "$hyprctl_bin" eval "
    $(cat ${hyprcaptureLua})"

    current="$(readlink -f "$root" 2>/dev/null):$settingsFile:$("$hyprctl_bin" version 2>/dev/null | head -n 1)"
    printf '%s\n' "$current" > "$stamp"
  '';
in
{
  inherit
    hy3Setup
    hyprExpo
    hyprexpoSetup
    hyprwindowshadeSetup
    hyprwinwrapSetup
    gloviewSetup
    hymissionSetup
    hyprcaptureSetup
    ;
}
