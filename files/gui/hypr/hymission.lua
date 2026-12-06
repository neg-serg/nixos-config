-- hymission: overview settings and trackpad gestures, pushed by `hyprctl eval`
-- after the generated hymission-setup helper loads the plugin. No session starts
-- it by default: Hymission needs the `shouldRenderWindow` hook GloView owns, so
-- only one of the two overviews can be loaded (loading this one by hand breaks
-- GloView). PLUGIN_INIT registers plugin.hymission.* and asks for a config
-- reload, so the settings cannot live in hyprland.lua.

-- A compositor reload keeps the plugin loaded but resets its config, so re-run
-- `hymission-setup`. An unknown key aborts the eval, so add new ones from the
-- plugin's README ("Configuration") deliberately. Only the overrides are listed
-- below; the whole upstream key set with its defaults is documented there.

--   hl.config({ plugin = { hymission = {
--     outer_padding_top = 32, workspace_strip_anchor = "left",
--     workspace_strip_thickness = 160, selected_expand_scale = 1.18,
--     backdrop_blur = 0, backdrop_color = "rgba(00000026)",
--   } } })

-- Gestures: three-finger vertical toggles the overview on the current workspace
-- scope; three-finger horizontal stays the native workspace swipe
-- (hyprland.lua) and ALT+three-finger-down stays with close.
hl.plugin.hymission.gesture({
  fingers = 3,
  direction = "vertical",
  action = "toggle",
})
