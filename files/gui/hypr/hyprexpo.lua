-- HyprExpo (workspace overview) configuration, pushed by `hyprctl eval` at
-- session start: hl.plugin.hyprexpo.* does not exist while hyprland.lua is
-- parsed, because the plugin is dlopen'd by the generated hyprexpo-setup helper
-- after that parse (modules/user/nix-maid/hyprland/main.nix). The helper
-- prepends a newline, since hyprctl would read a leading "--" as a flag.

-- Dispatcher: the `hypr-expo` helper (toggle | push | select), used by
-- SUPER+grave and the panel capsule. The 3-finger vertical gesture is below;
-- hyprland.lua already owns the 3-finger horizontal one (scrolling tape).

-- Mouse: the fork does not read buttons itself — `select` inspects the tile
-- under the pointer, and hyprland.lua binds the plain left button to it;
-- without that bind a click inside the overview does nothing.



hl.config({
  plugin = {
    hyprexpo = {
      -- The upstream combination for a dynamic grid with workspace labels and a
      -- wallpaper behind them. dynamic_grid sizes the grid from the workspaces
      -- that exist instead of counting columns. overview_mode = "grid" (upstream
      -- since v0.57.0; the 0.56 local patch that forced it is gone): `auto`, the
      -- default, would open the scrolling overview on a scrolling workspace.
      overview_mode = "grid",

      dynamic_grid = 1,
      -- Empty workspaces are drawn as tiles and can be selected like any other
      -- (upstream skips them): that is what makes the grid a place to *put* windows
      -- rather than just a picture of the ones that exist.
      skip_empty = 0,
      -- Token labels on the tiles — the a s d f g / q w e r t / z x c v b keys in
      -- the submap jump straight to a tile by its label.
      selection_label_enable = 1,
      fill_gaps = 0,
      mru_sort = 0,
      show_workspace_names = 1,
      label_pos = "top_right",
      label_size = 48,
      wallpaper_bg = 1,

      columns = 3, -- only bounds the grid when dynamic_grid is off
      gaps_in = 5,
      -- Outer inset: the grid floats a little away from the screen edges instead of
      -- touching them (0 = edge to edge). Logical pixels — 16 reads as a calm margin
      -- on the 4K panel at scale 2.
      gaps_out = 16,
      -- Backdrop behind the tiles when there is no wallpaper to show (wallpaper_bg = 1
      -- paints the wallpaper itself): the neg canvas, not a flat grey.
      bg_col = "rgb(000000)",

      -- This fork only frames tiles that carry state (current, focused, hovered);
      -- idle tiles stay bare and border_color is unused by the renderer. Colours
      -- are the neg roles, and the two loud states take a 45° two-stop gradient
      -- the plugin accepts as "rgba(...) rgba(...) <deg>" (parseGradientSpec).
      -- Corners stay square like the desktop itself. 4px = 8 physical pixels at
      -- scale 2: a deliberate frame around the state tiles, not a hairline.
      border_width = 4,
      border_color = "rgba(1c334eff)",     -- unused for idle tiles (see above)
      border_color_hover = "rgba(367cb0ff)", -- ops1: quiet, the pointer is enough
      border_color_current = "rgba(005fafff) rgba(367cb0ff) 45deg", -- ops3 -> ops1
      border_color_focus = "rgba(d1e5ffff) rgba(a5c1e6ff) 45deg",   -- whit -> high
      tile_rounding = 0,
      tile_rounding_power = 2.0,

      -- Drag/drop preview: upstream paints it flat green, which is the only green in
      -- the whole rice. ops3 at 14% alpha, the active target a touch stronger, and the
      -- dragged tile keeps the focus frame (drag_drop_source_border_color empty falls
      -- back to border_color_focus).
      drag_drop_proxy_color = "rgba(005faf24)",
      drag_drop_proxy_active_color = "rgba(367cb03d)",
      drag_drop_proxy_border_color = "rgba(005fafff)",
      drag_drop_proxy_border_width = 4,
      drag_drop_proxy_rounding = 0,

      -- Labels: the terminal font, text in the palette's whites, selection tokens in
      -- the accent colour instead of the upstream orange (they are the same tokens the
      -- hyprexpo submap jumps by).
      label_font_family = "Iosevka",
      label_color = "rgba(d1e5ffff)", -- whit: the palette's light text
      -- The per-state label colours default to upstream cyan/orange, which is the one
      -- thing that visibly fights the palette; keep them inside it.
      label_color_hover = "rgba(a5c1e6ff)",
      label_color_focus = "rgba(d1e5ffff)",
      label_color_current = "rgba(a5c1e6ff)",
      workspace_number_color = "rgba(7387a1ff)", -- darkhigh: muted numbers
      label_bg_color = "rgba(15181f88)", -- translucent dnorm, not pure black
      selection_label_color = "rgba(a5c1e6ff)", -- tokens in the accent, not orange
      workspace_method = "center current",

      -- Keys the overview handles itself; arrows, return, escape and tile
      -- selection live in the `hyprexpo` submap in hyprland.lua, which the plugin
      -- enters while the overview is open.

      -- The fork handles the mouse itself: a press picks the tile under the cursor
      -- and drags a window between tiles. On by choice — the price is that a
      -- capsule click can also pick the tile under the bar, so SUPER+grave stays
      -- the clean way in. 0 = keyboard-only.
      drag_drop_enable = 1,
      -- Packaged option (hyprexpo-click-swallow.patch): 1 = log every mouse button
      -- the overview sees with the decision it made (orphan release ignored /
      -- selection / nothing hovered) — that is how the "capsule click opens and
      -- comes right back" report was traced to an orphan release.
      -- click_debug = 1,
      cancel_key = "escape",
      show_cursor = 1,
      keynav_enable = 1,
      number_key_mode = "workspace", -- digits pick global workspace IDs
      keynav_wrap_h = 1,
      keynav_wrap_v = 1,
      keynav_reading_order = 0,

      -- Follow-your-finger swipe. direction = vertical: the 3-finger horizontal
      -- swipe is already an hl.gesture() workspace bind.
      gesture_fingers = 3,
      gesture_direction = "vertical",
      gesture_distance = 200,
    },
  },
})
