#
# Hyprland plugin stack: the design notes, upstream links, the test procedure
# and the update steps live in ./README.md; the setup helpers are in
# ./plugins.nix, and this file wires them into the system.
#
# Known upstream crash (observed 2026-10-17 08:23, Hyprland 0.56.2): an internal
# assertion fired inside CHyprOpenGLImpl::begin while a monitor frame began to
# render (page-flip path, drmHandleEvent -> renderMonitor -> beginRender). The
# compositor aborted, systemd's crash handler restarted it with --safe-mode, and
# a reboot followed. The backtrace points at the renderer's begin pass, not at a
# plugin frame, so there is nothing to patch here; if it recurs, capture
# `coredumpctl info <pid>` and compare the frame before reporting upstream.

{
  pkgs,
  lib,
  config,
  neg,
  repoRoot,
  inputs ? null,
  ...
}:
let
  guiEnabled = config.lib.neg.enabled "gui";

  environment = import ./environment.nix { inherit lib pkgs; };
  services = import ./services.nix {
    inherit
      lib
      pkgs
      inputs
      neg
      repoRoot
      ;
  };
  files = import ./files.nix { inherit lib neg config; };

  # Unit constructor for the session-phase unit below — the same helper
  # services.nix builds for its modules.
  systemdUser = neg.systemdUser lib;
  plugins = import ./plugins.nix { inherit pkgs lib config; };

  # pic-notify unconditionally copies the file path text via wl-copy, which would
  # overwrite the image/png clipboard set by the screenshot binds (and by the
  # toast's Copy button). Shadow wl-copy with `true` in screenshot-toast.service
  # only; pic-notify still writes screenshot-event.json and the notify fallback.
  toastNoClipboard = pkgs.runCommand "screenshot-toast-no-clipboard" { } ''
    mkdir -p $out
    ln -s ${pkgs.coreutils}/bin/true $out/wl-copy
  '';

  # No glass plugin: 0.57 has blur materials built in (decoration:blur:variant)
  # and hyprliquid was never ported past 0.56, so nothing is loaded for glass.
  # Per-window shaders keep coming from HyprWindowShade's .so.
  hyprlandLuaText =
    builtins.replaceStrings
      [
        "@hy3_setup@"
        "@hyprexpo_setup@"
        "@hyprwindowshade_setup@"
        "@hyprwinwrap_setup@"
        "@gloview_setup@"
        "@hyprpolkitagent@"
      ]
      [
        "${plugins.hy3Setup}/bin/hy3-setup"
        "${plugins.hyprexpoSetup}/bin/hyprexpo-setup"
        "${plugins.hyprwindowshadeSetup}/bin/hyprwindowshade-setup"
        "${plugins.hyprwinwrapSetup}/bin/hyprwinwrap-setup"
        "${plugins.gloviewSetup}/bin/gloview-setup"
        "${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent"
      ]
      (builtins.readFile (config.lib.neg.path "files/gui/hypr/hyprland.lua"));
in
{
  # System-level Hyprland pieces (compositor overlay) — consolidated here from
  # the old `modules/nix` Hyprland module so the whole compositor stack lives in
  # one domain.
  imports = [ ./overlay.nix ];

  config = lib.mkIf guiEnabled (
    lib.mkMerge [
      {
        # The *-setup helpers are in PATH as well, so plugin settings can be (re)applied in a
        # running session without logging out (the start hook only fires on start).
        environment.systemPackages = services.packages ++ [
          plugins.hy3Setup # loads the hy3 layout plugin; re-run to re-select the layout in a live session
          plugins.hyprexpoSetup
          plugins.hyprwindowshadeSetup
          plugins.hyprwinwrapSetup # loads the plugin and (re)applies the background-window declarations
          plugins.gloviewSetup # loads the macOS-style overview plugin (dispatch: hl.plugin.gloview.toggle())
          plugins.hymissionSetup # loads the Mission-Control plugin by hand; left out of the start hook — it needs GloView's shouldRenderWindow hook
          plugins.hyprcaptureSetup # loads the plugin and (re)applies the screenshot/recording settings
          plugins.hyprExpo # `hypr-expo toggle|push`: loads the overview plugin on demand
        ];

        systemd.user.targets = services.systemdTargets;
        systemd.user.services = services.systemdServices // {
          # HyprCapture starts with the session target because a greetd login
          # never re-parses hyprland.lua, and because PLUGIN_INIT reloads the config,
          # so the load must not run while that file is being parsed. The
          # helper is idempotent and pushes the settings from
          # files/gui/hypr/hyprcapture.lua after the load.
          hyprcapture = systemdUser.mkUserService {
            presets = [ "oneshot" ];
            description = "Load HyprCapture and push the screenshot/recording settings";
            wantedBy = [ "hyprland-session.target" ];
            bindsTo = [ "hyprland-session.target" ];
            after = [ "hyprland-session.target" ];
            serviceConfig.ExecStart = "${plugins.hyprcaptureSetup}/bin/hyprcapture-setup";
          };

          # Screenshot feedback: HyprCapture saves captures into the shots
          # directory and its own notification/thumbnail are disabled (see
          # files/gui/hypr/hyprcapture.lua), so this service is what fires the
          # shell's toast (pic-info -> pic-notify) for a capture that landed
          # there. The screenshot-toast.path unit triggers it.
          screenshot-toast = systemdUser.mkUserService {
            presets = [ "oneshot" ];
            description = "Show the screenshot toast for a new capture";
            # Directory PathChanged fires in bursts (write/rename/delete); never
            # let the default 5-per-10s start limit kill the toast permanently.
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig = {
              # A user unit starts with a minimal PATH: pic-info/pic-notify live
              # in ~/.local/bin, the tools they call come from the system profile,
              # and toastNoClipboard masks wl-copy for pic-notify only.
              ExecStart = "%h/.local/bin/screenshot-toast";
              Environment = [ "PATH=${toastNoClipboard}:%h/.local/bin:/run/current-system/sw/bin:\${PATH}" ];
            };
          };
        };

        # PathChanged fires on directory mutations and write closes, and a capture
        # is written in place — so screenshot-toast still waits for the PNG IEND
        # trailer before it announces anything (see the script). The watch also
        # fires for a delete or a rename — the script ignores files older than
        # ~20 s, so only a fresh capture can pop a toast. Session-scoped:
        # outside the session nothing should write the toast event file for a
        # shell that is not running yet.
        systemd.user.paths.screenshot-toast = {
          description = "Watch the shots directory for new captures";
          wantedBy = [ "hyprland-session.target" ];
          partOf = [ "hyprland-session.target" ];
          unitConfig.StartLimitIntervalSec = 0;
          pathConfig = {
            PathChanged = "${config.lib.neg.homeDir}/pic/shots";
            Unit = "screenshot-toast.service";
          };
        };
      }

      (files.generateFileLinks {
        hyprlandConfText = environment.hyprlandConf;
        inherit hyprlandLuaText;
      })
    ]
  );
}
