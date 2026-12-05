{
  lib,
  pkgs,
  inputs,
  neg,
  repoRoot,
  ...
}:
let
  r = neg.rooted repoRoot;

  # Hyprland window picker (Rust): reads the client list and focuses the entry
  # chosen in vicinae's dmenu; the package wrapper puts hyprctl and vicinae on
  # PATH.
  hyprWinList = pkgs.neg.hypr-win-list;

  # Scratchpad geometry persistence daemon (Rust). The package wrapper puts
  # hyprctl on PATH: systemd user services run with a minimal PATH, so the
  # daemon could never call it otherwise.
  scratchpadGeometry = pkgs.neg.scratchpad-geometry;
  # Fallback frost for a scratchpad pane (see kitty-glass-frost.sh): a heavily
  # blurred, darkened slice of the current wallpaper pushed into the pane as kitty's
  # background image. The launcher does not use it (the compositor's own frost
  # carries the panes), but it stays installed: one line in `kitty-glass` below
  # brings it back.
  kittyGlassFrost = pkgs.writeShellScriptBin "kitty-glass-frost" (
    builtins.replaceStrings
      [ "@hyprctl@" "@kitten@" ]
      [ "${lib.getExe' pkgs.hyprland "hyprctl"}" "${lib.getExe' pkgs.kitty "kitten"}" ]
      (r.readFile "modules/user/nix-maid/hyprland/kitty-glass-frost.sh")
  );

  # The lock command every launch path shares: hypridle's lock_cmd, the
  # pre-sleep unit and Super+Shift+L. The XKB group is forced to `us` before
  # hyprlock starts, because the lock surface inherits the group of the last
  # focused window, `kb_options` is empty in hyprland.lua (no key switches it),
  # and a Latin password typed in the `ru` group is rejected by pam_unix with
  # no way back: the lock hides the field and offers nothing but the password
  # (2026-12-05, idle lock: two rejected attempts, the only escape was killing
  # hyprlock). Group 0 is `us` under the invariant kb_layout = "us,ru".
  # hyprctl failure must not block the lock, so the reset is best-effort.
  hyprlockUs = pkgs.writeShellScriptBin "hyprlock-us" ''
    ${lib.getExe' pkgs.hyprland "hyprctl"} switchxkblayout all 0 >/dev/null 2>&1 || true
    exec ${lib.getExe' pkgs.hyprlock "hyprlock"} "$@"
  '';

in
{
  # Helper scripts for the themed unit files (./glass.nix, ./scratchpad.nix)
  # and the package list below; the aggregator passes each one where it is used.
  helpers = {
    inherit
      hyprWinList
      scratchpadGeometry
      kittyGlassFrost
      hyprlockUs
      ;
  };

  packages = [
    pkgs.hypridle # idle daemon (runs the lock command below on idle)
    pkgs.hyprlock # session lock screen: black fade, password field (config: hyprlock.conf)
    hyprlockUs # hyprlock with the XKB group forced to us — the one lock command (see above)
    pkgs.hyprpolkitagent # Polkit authentication agent for Hyprland
    kittyGlassFrost # fallback pane frost (baked wallpaper slice; unused by the launcher)
    pkgs.wayvnc # VNC server for wlroots-based Wayland compositors
    pkgs.wayback-x11 # X11 compatibility layer for wlroots/Xwayland
    pkgs.wl-clipboard # Command-line copy/paste utilities for Wayland

    pkgs.hyprcursor # modern cursor theme format for Hyprland
    pkgs.hyprpicker # color picker for Wayland/Hyprland
    pkgs.hyprprop # Hyprland property helper
    pkgs.hyprutils # assorted Hyprland utilities
    inputs.raise.defaultPackage.${pkgs.stdenv.hostPlatform.system} # run-or-raise for Hyprland
    hyprWinList # Hyprland window list via vicinae

    pkgs.hyprscratch # sashetophizika/hyprscratch with event-listener keep-alive fix

    scratchpadGeometry # persist scratchpad geometry across show/hide cycles
    pkgs.neg.niri-screen-time # screen time tracker: per class/window-title time daemon + report CLI

    # hyprmusic script
    (pkgs.writeScriptBin "hyprmusic" ''
      #!/bin/sh
      set -euo pipefail
      case "''${1:-}" in
        next) MEMBER=Next ;;
        previous) MEMBER=Previous ;;
        play) MEMBER=Play ;;
        pause) MEMBER=Pause ;;
        play-pause) MEMBER=PlayPause ;;
        *) echo "Usage: $0 next|previous|play|pause|play-pause"; exit 1 ;;
      esac
      exec dbus-send \
        --print-reply \
        --dest="org.mpris.MediaPlayer2.$(${lib.getExe pkgs.playerctl} -l | head -n 1)" \
        /org/mpris/MediaPlayer2 \
        "org.mpris.MediaPlayer2.Player.$MEMBER"
    '')
    # Glass scratchpad terminal. The compositor frosts what is behind a window, so the
    # terminal itself has to be translucent for the backdrop to read through:
    # kitty's 0.88 default is nearly opaque and showed no glass at all. 0.85 black
    # keeps a hint of frost while staying decisively darker than the media card
    # (0.45) — a terminal that faint competes with its own text. Measured over an
    # opaque 200-grey window: 0.96 -> (6,6,6), 0.92 -> (11,11,11),
    # 0.85 -> (24,24,24), 0.70 -> (49,49,49).
    #
    # The opacity can be tuned without a rebuild: write a number into
    # ~/.config/kitty/glass-opacity (all scratchpads) and reopen the pane — the
    # file is picked up per launch, so a rebuild is only needed to change the
    # per-class default here.
    # Used by the scratchpad binds in files/gui/hypr/hyprland.lua.
    (pkgs.writeShellScriptBin "kitty-glass" ''
      class=""
      previous=""
      for arg in "$@"; do
        [ "$previous" = "--class" ] && class="$arg"
        previous="$arg"
      done

      # One default for every pane; the override file below still wins.
      opacity=0.85
      override="$HOME/.config/kitty/glass-opacity"
      [ -r "$override" ] && opacity="$(head -n 1 "$override" | tr -d '[:space:]')"
      case "$opacity" in
        [0-9]*|0.*|1) ;;
        *) opacity=0.85 ;;
      esac
      # Colour code by purpose: each scratchpad gets its own dark tint, so the
      # window says what it is before the title is read. Kept close to black —
      # the tint sits under the compositor's glass, it does not replace it.
      # The panel's switch: off means "no tinting at all", i.e. kitty's own
      # background for every scratchpad.
      tint_enabled=1
      if command -v jq >/dev/null 2>&1; then
        setting="$(jq -r 'if has("scratchpadTint") then .scratchpadTint else true end' "$HOME/.config/quickshell/Settings.json" 2>/dev/null)"
        [ "$setting" = "false" ] && tint_enabled=0
      fi

      case "$class" in
        rebuild)  tint="#171008" ;; # warm — the rebuilds it runs
        torrment) tint="#08131a" ;; # cold blue — downloads
        vpn)      tint="#08160f" ;; # green — the tunnel
        mixer)    tint="#181207" ;; # amber — audio
        teardown) tint="#0b0d11" ;; # neutral slate — system overview
        *)        tint="#000000" ;;
      esac

      [ "$tint_enabled" = 1 ] || tint="#000000"

      # A little inset so the TUI does not run into the glass edge; kitty's own
      # config keeps 0 for ordinary terminals.
      exec ${lib.getExe pkgs.kitty} -o background_opacity="$opacity" \
        -o background="$tint" -o window_padding_width=8 "$@"
    '')
    # hypr-fix script (Reload Hyprland config)
    (pkgs.writeShellScriptBin "hypr-fix" ''
      set -euo pipefail
      ${lib.getExe pkgs.libnotify} "System Fix" "Reloading Hyprland config..."
      hyprctl reload
      ${lib.getExe pkgs.libnotify} "System Fix" "Done."
    '')
    # hypr-reload script
    (pkgs.writeShellScriptBin "hypr-reload" ''
      set -euo pipefail
      # Reload Hyprland config (ignore failure to avoid spurious errors)
      hyprctl reload > /dev/null 2>&1 || true
    '')
    # hypr-start script (fixes race conditions)
    (pkgs.writeShellScriptBin "hypr-start" (r.readFile "modules/user/nix-maid/hyprland/hypr-start.sh"))
    pkgs.neg.hypr-rearrange # move windows to the workspaces the config routes them to
  ];
}
