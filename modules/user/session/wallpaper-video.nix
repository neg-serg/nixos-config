##
# Module: user/session/wallpaper-video — mpv loops a rendered clip in a
# full-screen window that hyprwinwrap pins behind the desktop.
##

# Clip: %h/pic/wl/video/waterfall_loop.mp4, rendered in the local ComfyUI stack
# (`~/.local/bin/comfyui`; HSA_OVERRIDE_GFX_VERSION=12.0.0 is required or HIP
# finds no GPU) with HunyuanVideo 1.5 480p I2V: 768x480, 97 frames, 8 steps,
# CFG 1.0, euler. Without CLIPVision feeding HunyuanVideo15ImageToVideo the
# scene drifts mid-clip; with it the start image holds. ~16 min per render
# (--cpu-vae decodes on the CPU); tail cross-faded into the head, 1 s.

# Flag: features.gui.wallpaperVideo (default off). wl-daemon is the normal
# wallpaper owner and this window is pinned above its still image, so the two
# are meant to run one at a time.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;
in
{
  config = lib.mkIf (config.lib.neg.enabled "gui.wallpaperVideo") {
    systemd.user.services.wallpaper-video = systemdUser.mkUserService {
      presets = [
        "graphicalSession"
        "restartOnFailure"
      ];
      description = "Looped video wallpaper (mpv + hyprwinwrap)";
      after = [ "graphical-session.target" ];
      unitConfig = {
        # No clip, no unit: keeps the service out of other users' managers and
        # stops a retry loop when the video has not been rendered yet.
        ConditionPathExists = "%h/pic/wl/video/waterfall_loop.mp4";
      };
      serviceConfig = {
        Type = "simple";
        # --wayland-app-id must match `class` in files/gui/hypr/hyprwinwrap.lua.
        # --no-config is deliberate: the user's mpv config injects uosc and
        # mpv-mpris, so the wallpaper would draw an OSD and show up as a player.
        ExecStart = lib.concatStringsSep " " [
          (lib.getExe pkgs.mpv)
          "--no-config"
          "--loop-file=inf"
          "--no-audio"
          "--no-osc"
          "--no-input-default-bindings"
          "--title=waterfall-bg"
          "--wayland-app-id=waterfall-bg"
          "--panscan=1.0"
          "--really-quiet"
          "%h/pic/wl/video/waterfall_loop.mp4"
        ];
        RestartSec = 5;
      };
    };
  };
}
