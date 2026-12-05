# Setup helpers for the Hyprland plugin stack: one `*-setup` binary per plugin
# plus `hypr-expo`, the on-demand entry point for the workspace overview.
#
# They are exported for `main.nix`: the helpers go into
# `environment.systemPackages`, replace the `@*_setup@` placeholders in
# `hyprland.lua` and one of them backs the `hyprcapture` user unit. The design
# notes, upstream links and the test/update procedure live in `./README.md`.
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

  # hy3 is built by mkHyprlandPlugin against the same compositor revision, so @hy3_setup@ only has
  # to dlopen it — the layout is selected by `general:layout = "hy3"` in hyprland.lua. hyprspace
  # stays dropped: its old CCompositor/monitor API no longer matches the current compositor.
  # A plugin has to be loaded before its config keys exist, and it cannot be
  # dlopen'd while hyprland.lua is still being parsed — so the .so is loaded from
  # the session-start hook and the settings (files/gui/hypr/hyprexpo.lua, plain
  # config keys) are pushed
  # through `hyprctl eval`. builtins.replaceStrings (not pkgs.replaceVars): files.nix
  # assigns the lua text to a home-file `.text` entry, which must be a string.
  # hy3 (i3-style manual tiling). The plugin cannot be dlopen'd while
  # hyprland.lua is being parsed, so it is loaded from the session-start hook;
  # the layout itself lives in hyprland.lua (`general:layout = "hy3"`). Until
  # this helper has run, that name is unknown and Hyprland falls back to
  # dwindle; the moment the algorithm registers, the compositor re-tiles every
  # workspace onto hy3 (CWorkspaceAlgoMatcher::registerTiledAlgo ->
  # updateWorkspaceLayouts). Idempotent, logs every run and polls
  # `hyprctl plugin list` for up to ~5 s: a load issued while the compositor is
  # still busy with the login transition does not always stick (the
  # hyprcapture/hymission lesson). Re-runnable in a live session
  # (`hy3-setup`), which is also how the layout can be re-selected without a
  # relogin.
  hy3Setup = pkgs.writeShellScriptBin "hy3-setup" ''
    hyprctl_bin=${lib.getExe' pkgs.hyprland "hyprctl"}
    plugin=${pkgs.hyprlandPlugins.hy3}/lib/libhy3.so

    exec >> "''${XDG_RUNTIME_DIR:-/tmp}/hy3-setup.log" 2>&1
    echo "--- $(date '+%F %T') hy3-setup"

    ${hy3Load.check}
    ${hy3Load.retry}
  '';

  # HyprExpo (workspace overview). `hypr-expo` is the one entry point for the panel
  # capsule click, the panel IPC and the SUPER+grave bind: evaluating a plugin
  # namespace that is not registered answers "ok" and does nothing, so the toggle
  # loads (and configures) the plugin itself whenever it is missing. That case is
  # real — the plugin is otherwise loaded only by the session-start hook, and a
  # session that parsed the deployed hyprland.lua while its baked-in
  # hyprexpo-setup path was already gone (an older generation, a GC run) comes up
  # with no hyprexpo at all, which made the capsule click look wired while the
  # overview never appeared.
  #
  # `hypr-expo select` is the third mode: the fork does not read mouse buttons on
  # its own, it only inspects the tile under the pointer when the `select` action is
  # invoked, so hyprland.lua binds the left button to it. That mode never loads the
  # plugin (a plain click must not pull one in) — while the overview is closed the
  # action is a no-op, which is what makes the bind safe.
  #
  # hyprexpo-setup keeps its load-then-push semantics (the .so is dlopen'd first,
  # then files/gui/hypr/hyprexpo.lua is pushed through `hyprctl eval`; re-runnable
  # in a live session to re-apply the file) and is now a thin wrapper over the same
  # script. Both go through hyprctl eval rather than a dispatch for the same
  # reason: the plugin is dlopen'd *after* hyprland.lua is parsed, so
  # hl.plugin.hyprexpo is nil while that file is read, and in Lua config mode
  # `hyprctl dispatch hyprexpo:expo toggle` only mangles the name into
  # `hl.dispatch(hyprexpo:expo toggle)` and dies with "expected a dispatcher"
  # (reproduced in a nested 0.56.2 instance; see the header of `README.md`).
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
            # This helper is the only thing that configures the plugin, so a session
            # that re-initialised it — a compositor reload, a build swapped in for
            # testing — otherwise opens the overview with the plugin's defaults: the
            # workspace capsule then looks nothing like the overview a manual
            # `hypr-expo toggle` gives after a push (the reported "dull mess"). One
            # eval of hyprexpo.lua is cheap enough to do per click.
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
            # Bound to the left button in hyprland.lua: the fork does not read mouse
            # buttons itself, it only looks at the pointer when this action is invoked.
            # Deliberately no plugin load here — a plain click must not pull the plugin
            # in (and the action is a no-op while the overview is closed, so the bind
            # can sit on the plain button).
            #
            # A click that lands on the bar belongs to the shell: the workspace capsule
            # toggles the overview, and a tile under the bar's position is not what the
            # pointer is aiming at. Without this split the click both closed the
            # overview (through the capsule) and jumped to the tile sitting under the
            # bar — reported as "it switches me to dev again".
            #
            # Second half of the same story: the click that *opened* the overview comes
            # back as a select a few milliseconds later (the release of the capsule click
            # lands on the overview that is now covering the screen), which selects the
            # tile under the pointer and closes the overview again — "it opens and returns
            # back on its own". The toggle branch stamps every toggle in
            # $XDG_RUNTIME_DIR/hypr-expo-last-toggle; reuse that stamp as a swallow window
            # so the click that opened the overview can never be read back as a choice.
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
            #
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

  # Hymission (Mission-Control overview): load-then-push like hyprexpo/gloview,
  # plus the load retry used by the other setup helpers. Its PLUGIN_INIT registers the
  # plugin.hymission.* config keys, the Lua factories
  # (hl.plugin.hymission.toggle/open/close/stage_*/gesture) and asks for a
  # config reload, so none of that exists while hyprland.lua is parsed:
  # files/gui/hypr/hymission.lua is pushed with `hyprctl eval` after the load,
  # and the binds in hyprland.lua are lazy closures resolving the namespace at
  # press time. Re-runnable in a live session (`hymission-setup`) — also the way
  # to re-apply the settings after a compositor reload, which keeps the loaded
  # plugin but resets its config to the plugin defaults.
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

  # HyprCapture (screenshots/recording): loaded with the session target (the
  # user unit below), not from hyprland.lua. Its PLUGIN_INIT calls
  # HyprlandAPI::reloadConfig() to register the plugin.hyprcapture.* keys, and a
  # load issued while hyprland.lua is still being parsed would re-enter the
  # config parser mid-file; the binds in hyprland.lua are lazy functions, so
  # they resolve the namespace at press time. Re-runnable in a live session
  # (`hyprcapture-setup`); the load of an already loaded plugin fails
  # harmlessly.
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

    # The plugin (217 MiB with its TFLite runtime and models) is not in the
    # system closure: the on-demand root below pins the flake attr, and the
    # retry loop polls `hyprctl plugin list`, so the build happens inside the
    # same window as the load retries. The package embeds its own
    # bin/hyprcapture-ui path, which is the same store path the root pins.
    #
    # The plugin dlopen's aquamarine/hyprutils out of its own closure, so a pin
    # built against an older compositor corrupts the running one (2026-11-24:
    # the aquamarine 0.15.1 plugin loaded into 0.16.0 destroyed the CBackend and
    # left the compositor wedged on the dead session's poll fds). Resolve the
    # flake attr on every load so the pin tracks the compositor; the build is a
    # cache hit unless Hyprland moved.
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
