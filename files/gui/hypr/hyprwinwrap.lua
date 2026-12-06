-- hyprwinwrap: background-window declarations, pushed by `hyprctl eval` right
-- after the generated hyprwinwrap-setup helper loads the plugin — the calls
-- cannot live in hyprland.lua, which is parsed before any plugin can load, so
-- hl.plugin.hyprwinwrap would be nil there.

-- Any window can sit behind the desktop. Match `class` and/or `title` exactly
-- (not a regex — find them with `hyprctl clients`); pos_*/size_* are percentages
-- of the screen and `layer` orders several windows (higher renders on top):
--   hl.plugin.hyprwinwrap.window({ class = "window-bg", layer = 0, ... })
-- `hl.plugin.hyprwinwrap.focus("<class-or-title>")` toggles a window forward;
-- calling it again (or focusing anything else) sends it back.

-- Active declaration: the looped waterfall played by the wallpaper-video user
-- service (modules/user/session/wallpaper-video.nix), which passes the same
-- class/title/app-id. Clip: ~/pic/wl/video/waterfall_loop.mp4.
hl.plugin.hyprwinwrap.window({
  class = "waterfall-bg",
  title = "waterfall-bg",
  layer = 0,
  pos_x = 0,
  pos_y = 0,
  size_x = 100,
  size_y = 100,
})
