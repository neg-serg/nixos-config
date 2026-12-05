{
  lib,
  neg,
  config,
  ...
}:
let
  # Fragment shaders for HyprWindowShade: linked as a directory so the paths in
  # hyprwindowshade.lua (~/.config/hypr/shaders/<name>.glsl) resolve.
  shadeDir = config.lib.neg.path "files/gui/hypr/shaders";
  shadeDirLive = config.lib.neg.live "files/gui/hypr/shaders";
  shadeNames = builtins.attrNames (builtins.readDir shadeDir);
  ruHotkeys = config.features.input.ruHotkeys or { };
  ruHotkeysEnabled = ruHotkeys.enable or false;
  usClasses = ruHotkeys.usClasses or [ ];
  usIdx = toString (ruHotkeys.usLayoutIndex or 0);
in
{
  generateFileLinks =
    {
      hyprlandConfText,
      hyprlandLuaText,
    }:
    neg.mkHomeFiles (
      {
        ".config/hypr/hyprland.conf".text = hyprlandConfText;

        ".config/hypr/hyprland.lua".text = hyprlandLuaText;

        # The lock screen config is self-contained (hyprlock's source/glob
        # directives do not follow Nix-store symlinks reliably), so it is a
        # single file rather than a directory of fragments.
        ".config/hypr/hyprlock.conf".text = config.lib.neg.readFile "files/gui/hypr/hyprlock.conf";

        # HyprWindowShade rules (per-window / per-layer fragment shaders). Pushed
        # into the running session by hyprwindowshade-setup, same load-then-push
        # pattern as hyprland.lua.
        ".config/hypr/hyprwindowshade.lua".text =
          config.lib.neg.readFile "files/gui/hypr/hyprwindowshade.lua";

        # Hyprwinwrap background-window declarations. Pushed by
        # hyprwinwrap-setup; the plugin itself is loaded at session start.
        ".config/hypr/hyprwinwrap.lua".text = config.lib.neg.readFile "files/gui/hypr/hyprwinwrap.lua";

        # Hymission (Mission Control) settings and trackpad gestures. Pushed by
        # hymission-setup after the .so is loaded, same load-then-push pattern.
        ".config/hypr/hymission.lua".text = config.lib.neg.readFile "files/gui/hypr/hymission.lua";

        # HyprCapture settings (screenshot/recording directories). Pushed by
        # hyprcapture-setup after the plugin is loaded — the plugin registers
        # its config keys in PLUGIN_INIT, so they do not exist while
        # hyprland.lua is parsed.
        ".config/hypr/hyprcapture.lua".text = config.lib.neg.readFile "files/gui/hypr/hyprcapture.lua";

        ".config/hypr/hypridle.conf".text = ''
          # Hypridle — idle configuration
          # 2 min idle → lock with the black fade-out screen (hyprlock.conf).
          # No DPMS off: the monitor stays powered and the lock screen itself is
          # the blackout, which avoids the DPMS wake-up bug.
          #
          # Absolute paths are required: the hypridle user service runs with a
          # minimal PATH (coreutils only), so bare pidof/hyprlock resolve to
          # "command not found" and the screen never locks.
          #
          # `hyprlock-us` (compositor-helpers.nix) resets the XKB group to us
          # before locking: the lock inherits the group of the last focused
          # window and cannot switch it, so a ru-group lock rejects a Latin
          # password with no way out. The pidof guard then sees the exec'd
          # hyprlock and never starts a second instance.

          general {
              lock_cmd = /run/current-system/sw/bin/pidof hyprlock || /run/current-system/sw/bin/hyprlock-us
          }

          listener {
              timeout = 120
              on-timeout = /run/current-system/sw/bin/pidof hyprlock || /run/current-system/sw/bin/hyprlock-us
          }
        '';

        # Hyprscratch config: Telegram scratchpad (name without dots — togglespecialworkspace breaks on '.')
        # Only scratchpads whose class/command must live in the daemon config
        # belong here: the other pads pass the command on the bind, and the daemon
        # then derives the class from the pad *name* (the kitty pads make that
        # name the class via --class). Pads whose float/size/move come from a
        # window rule in hyprland.lua need no entry here: the daemon has no
        # `offset` field (it logged "Unknown scratchpad field 'offset'" on every
        # parse).
        ".config/hypr/hyprscratch.conf".text = ''
          telegram {
              class = org.telegram.desktop
              # The on-demand launcher (modules/user/session/chat.nix) is the only
              # Telegram executable on PATH: the package's own binary is named
              # `Telegram`, and a bare `Telegram` here spawned nothing after
              # Telegram moved out of the system closure (2026-11-03).
              command = telegram-desktop
              options = special
              # Fresh spawns land right-aligned; user geometry (saved by
              # scratchpad-geometry.service) wins once the window is moved.
              rules = size monitor_w*0.3 monitor_h-60; move monitor_w*0.7-8 8
          }
        '';

        # Ensure local.d directory exists with at least one .lua file so the glob never fails
        ".config/hypr/local.d/00-override.lua".text =
          "-- Local Hyprland overrides (Lua API)
-- Use hl.env(), hl.config(), hl.bind(), hl.window_rule() etc.
-- See ~/.config/hypr/hyprland.lua for reference
";
      }
      // (neg.mkDirLinks ".config/hypr/shaders" shadeDirLive shadeNames)
      // lib.optionalAttrs ruHotkeysEnabled {
        # Config of the layout daemon (features.input.ruHotkeys, see
        # hyprland/ru-layout.nix). `keyboards` stays unset on purpose: the daemon
        # learns every keyboard that emits an `activelayout` event, so no device
        # names are pinned here (kanata's virtual device included).
        # `default_layouts` maps an XKB group index to the Hyprland window classes
        # pinned onto it on focus; the class list comes from usClasses. A window
        # matching nothing starts on group 0 (= `us` for kb_layout = "us,ru") and
        # keeps whatever it was switched to.
        ".config/hyprland-per-window-layout/options.toml".text = ''
          # Generated by modules/user/nix-maid/hyprland/files.nix — do not edit.

          [[default_layouts]]
          ${usIdx} = [${lib.concatMapStringsSep ", " (c: ''"${c}"'') usClasses}]
        '';
      }
    );
}
