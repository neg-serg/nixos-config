# Hyprland Plugins

Design notes for the plugin stack: what is pinned, how a plugin is loaded and configured, and how to
test or update one. `main.nix` wires the stack, `plugins.nix` builds the `*-setup` helpers and
`files/gui/hypr/` holds the Lua settings they push. This text used to be the `main.nix` header; keep
it in sync with the code it describes.

Known upstream crash (observed 2026-10-17 08:23, Hyprland 0.56.2): an internal assertion fired
inside CHyprOpenGLImpl::begin while a monitor frame began to render (page-flip path, drmHandleEvent
-> renderMonitor -> beginRender). The compositor aborted, systemd's crash handler restarted it with
--safe-mode, and a reboot followed. The backtrace points at the renderer's begin pass, not at a
plugin frame, so there is nothing to patch here; if it recurs, capture `coredumpctl info <pid>` and
compare the frame before reporting upstream.

This note pulls together every moving part of the Hyprland plugin stack so the plugins stay aligned
with the compositor without hopping across multiple files. hy3 is the layout; the other plugins
(exposé, shaders, background windows and capture) are documented under
[Current plugins](#current-plugins).

## Source of Truth and Pinning

- The compositor and hy3 come from nixpkgs; their dedicated flake inputs are gone, so one nixpkgs
  update moves them together. hy3 is compiled by `mkHyprlandPlugin` against the same compositor
  revision. Its `PLUGIN_INIT` compares an API hash and refuses to load on a mismatch, so an
  independently pinned plugin source must not be reintroduced.
- `modules/user/nix-maid/hyprland/overlay.nix` adds the local compositor/Aquamarine crash guards and
  imports the third-party plugin recipes from nixos-pkgs, including hy3's source pin (same upstream
  tag) and the local detach patch. Everything is gated behind `features.gui.enable` so headless
  hosts skip the `pkgs.hyprland` evaluation.
- `pkgs.xdg-desktop-portal-hyprland` is plain nixpkgs (>= 1.4.1, event-loop hangup fix); the 1.4.0
  pin (rev `08d99f72`, ~160% CPU busy spin) was dropped with the input on 2026-09-29.

## Load Model

- Hyprland's Lua config mode auto-detects `hyprland.lua` and ignores the legacy `hyprland.conf`, and
  a plugin cannot be dlopen'd while that file is still being parsed: `plugin = …` lines do nothing
  and `hl.plugin.load` mid-parse is a no-op. Every plugin is loaded from the `hyprland.start` hook
  by a generated `*-setup` helper (`plugins.nix`), then configured by pushing its Lua settings file
  through `hyprctl eval`. The helpers are in `PATH` and idempotent, so they can be re-run in a live
  session.
- Loads sit before the login-phase branch of the hook: the compositor parses the config exactly
  once, so a plugin loaded only in the session branch never comes up on a greetd login.
- In Lua config mode `hyprctl dispatch` is only a deprecated shorthand and mangles plugin
  dispatchers ("expected a dispatcher"); the plugin's Lua namespace, evaluated with `hyprctl eval`,
  is the working path. Plugin dispatchers are dispatcher objects, so Lua callbacks run them with
  `hl.dispatch(factory(plugin))` — see the `hy3()` bind helper in `hyprland.lua`.

## Home Configuration Wiring

- Everything Hyprland lives under `modules/user/nix-maid/hyprland/` (one domain): `main.nix`
  assembles `environment.nix` (the `hyprland.conf` text) and `hyprlandLuaText` (the
  `@<plugin>_setup@` placeholder substitution in `hyprland.lua`), `files.nix` (home-file links:
  `hyprland.lua`, the plugin settings files, `hypridle.conf`) and `services.nix` (systemd user
  services + the Hyprland-related package set); `plugins.nix` holds the generated `*-setup` helpers.
  The helpers are added to `environment.systemPackages`.
- The start hook in `hyprland.lua` execs every helper; `hyprcapture-setup` additionally runs as a
  user unit on `hyprland-session.target`, because its load must not race the config parse or the
  login transition.

## Updating Hyprland + plugins

1. Bump nixpkgs (`tack update nixpkgs`) — the compositor and the nixpkgs-built plugins move
   together.
1. Third-party plugins pinned in `overlay.nix` (hyprexpo, GloView, Hymission, HyprWindowShade,
   hyprwinwrap) carry revs or patches pinned to a Hyprland commit; bump them with the compositor and
   re-check the patch headers.
1. Build `.#nixosConfigurations.<host>.config.system.build.toplevel` with
   `rom build ... -- --out-link result`, then activate that exact artifact with
   `just agent-switch "$(readlink -f result)"`.
1. A compositor reload keeps loaded plugins but resets their runtime config; re-run the affected
   `*-setup` helper. hy3 itself needs nothing beyond the load.

## Verification Checklist

- `nix path-info .#nixosConfigurations.<host>.pkgs.hyprlandPlugins.hy3` resolves the exact hy3 store
  path used by the configuration.
- `hyprctl plugin list` shows `Plugin hy3 by outfoxxed` (plus the session's other plugins).
- `hyprctl getoption general:layout` prints `str: hy3`, and
  `hyprctl getoption plugin:hy3:tabs:height` prints `int: 22` once the plugin has registered its
  config keys.
- `Hyprland --version` must match the commit the plugins were built against; both come from the same
  nixpkgs, so this holds automatically unless an overlay pin is bumped alone.
- To try a plugin without endangering the session, use a nested instance — see Testing a plugin
  without endangering the session (#testing-a-plugin-without-endangering-the-session).

## Current plugins

### hy3 (i3-style manual tiling — the layout)

- **Build**: `pkgs.hyprlandPlugins.hy3` is compiled by `mkHyprlandPlugin` against the same
  compositor revision. `hy3detach()` in `hyprland.lua` uses the `hy3:detach` dispatcher and
  `hy3.detach` Lua factory when available: the focused node floats above the layout while keeping
  its slot, so neighbours do not reflow and reattaching returns it to the same box. The helper stays
  a silent no-op when that interface is absent and shrinks a freshly detached window to
  `DETACH_SCALE` (70 %) of its box around the centre, so detaching the only window is visible. Keys:
  `ALT+E` → `e` (the special submap, replacing the core float toggle, which no-ops under hy3) and
  `d` in the tiling submap (`M4+minus`). Reattaching restores the tiled box, and a toggle on an
  already-floating node never resizes. Not `M4+SHIFT+F`: that is the pseudo-fullscreen toggle and
  the key parser is case-insensitive, so both would be one binding.
- **Load**: `hy3-setup` (`plugins.nix`) `hyprctl plugin load`s `lib/libhy3.so`, logs every run to
  `$XDG_RUNTIME_DIR/hy3-setup.log` and polls `hyprctl plugin list` for up to ~5 s (a load issued
  while the compositor is busy with the login transition does not always stick). The helper is
  re-runnable in a live session; the load sits before the login branch of the start hook, so the
  plugin is up for the whole session.
- **Layout selection**: `general:layout = "hy3"` in `files/gui/hypr/hyprland.lua` (parsed on every
  reload as well, so a reload keeps the layout while the plugin stays loaded). Before `hy3-setup`
  has run the name is unknown and Hyprland falls back to dwindle; as soon as the plugin registers
  the algorithm, `CWorkspaceAlgoMatcher::updateWorkspaceLayouts` re-tiles every existing workspace
  onto hy3 — that is what makes the static layout selection race-free. The per-workspace
  `layout = "scrolling"|"master"` rules the workspace table used to carry are gone: a rule's layout
  would shadow hy3.
- **Keys**: focus/move/tab binds go through the plugin's Lua factories — `hy3.move_focus` (M4+hjkl,
  arrows, M4+ALT+n/p/f/b), `hy3.move_window` (M4+CTRL+j/k and the tiling submap's SH+hjkl),
  `hy3.move_to_workspace` (M4+SHIFT+1..9/0), `hy3.make_group("tab")` (M4+CTRL+g), `hy3.focus_tab`
  (M4+CTRL+h/l, M4+CTRL+SHIFT+1..5), `hy3.expand` (M4+CTRL+e for expand, +SHIFT+e for shrink, +b for
  base; the same three on e/s/b in the tiling submap) and `hy3.change_group` (M4+CTRL+i flips the
  containing split h\<->v, M4+CTRL+t turns it into a tab group in place). The tiling submap adds
  `hy3.change_focus("raise"/"lower")` on h/l, `hy3.equalize` on `equal` and `hy3.toggle_focus_layer`
  on `f`. `hy3:expand`'s "maximize"/"fullscreen" modes parse but are empty switch cases in 0.57.0
  (src/Hy3Layout.cpp), so nothing is bound to them — the fullscreen-ish toggles stay M4+r /
  M4+SHIFT+f. The binds are lazy: hy3 is loaded *after* `hyprland.lua` is parsed, so the `hy3()`
  helper resolves `hl.plugin.hy3` at press time and skips silently when the plugin is not there.
- **Dormant tape keys**: the core layoutmsg binds (column width, consume/expel, fit/center, the
  scrolling keys) stay in the file but no-op on hy3 — `L(...)` passes no fallback for a hy3
  workspace. The per-app `scrolling_width` rules and the `scrolling`/`master` config blocks stay for
  the case where a workspace is put back onto a core layout.
- **Verified** (nested 0.56.2, 2026-10-16): `hyprctl plugin load libhy3.so` answers `ok` and
  `plugin list` reports `Plugin hy3 by outfoxxed`; `hl.config({general={layout="hy3"}})` flips
  `getoption general:layout` to `hy3` on the running instance; two spawned kitty windows are tiled
  by the plugin (`make_group("tab", {toggle=true})` adds its ~27 px tab bar: y 21→48, height −27 px)
  and `move_focus`/`move_window`/`focus_tab` all return `ok`; `Hyprland --verify-config` on the
  deployed `hyprland.lua` reports `config ok`; no crash lines in the nested log.

### hyprexpo (exposé / workspace overview)

- **Build**: `modules/user/nix-maid/hyprland/overlay.nix` — upstream retired hyprexpo from
  `hyprwm/hyprland-plugins` (which is why nixpkgs has no `hyprlandPlugins.hyprexpo`), so the
  maintained fork `sandwichfarm/hyprexpo` is built with nixpkgs' `mkHyprlandPlugin` helper. The rev
  is the fork's v0.57.0 release (`3ec4d82e…`), i.e. the plugin and the compositor are guaranteed to
  be the same commit family.
- **Load + configure**: the same load-then-push pattern as hyprexpo, in one command: `hypr-expo`
  (`modules/user/nix-maid/hyprland/plugins.nix`). `hypr-expo push` `hyprctl plugin load`s
  `libhyprexpo.so` and pushes `files/gui/hypr/hyprexpo.lua` through `hyprctl eval`;
  `hypr-expo toggle` loads and configures the plugin *only while it is not registered*, then evals
  the toggle. Both are in PATH.
- **Session start / live reconfiguration**: the `hyprland.start` hook runs `@hyprexpo_setup@`, a
  thin wrapper over `hypr-expo push` (load, then push the keys even when the plugin was already
  there), so an edited `hyprexpo.lua` is applied with `hyprexpo-setup` in a running session. That
  load sits at the very top of the `hyprland.start` handler, *before* its login-phase branch: the
  compositor parses this config once and the branch returns early, so a greetd login used to leave
  hyprexpo unloaded for the whole session (nothing re-parses the config after the password —
  hypr-start restarts units), and the capsule click therefore eval'd a nil namespace.
  HyprWindowShade is hoisted with it; the glass plugin deliberately stays in the session branch,
  where its own units load it after the login layer is gone.
- **Why the toggle loads the plugin itself**: `hyprctl eval` of `hl.plugin.hyprexpo.*` answers `ok`
  when the plugin is *not* loaded — the namespace is simply nil — so a session that lost it (the
  start hook never got it in, e.g. the deployed `hyprland.lua` was parsed while its baked-in
  `hyprexpo-setup` store path was already gone) had a workspace capsule whose click did nothing at
  all: the eval printed `ok` and the overview never appeared. The on-demand load is what keeps the
  capsule and `SUPER+grave` working there.
- **Bind**: `SUPER+grave` → `hypr-expo toggle` in `files/gui/hypr/hyprland.lua`. The toggle goes
  through `hyprctl` because the plugin is loaded *after* `hyprland.lua` is parsed, so
  `hl.plugin.hyprexpo` is nil at parse time. In Lua config mode
  `hyprctl dispatch hyprexpo:expo toggle` does **not** work — `dispatch` is a deprecated shorthand
  that rewrites the whole argument list into `hl.dispatch(hyprexpo:expo toggle)` and dies with
  "expected a dispatcher" (reproduced in a nested 0.56.2 instance); the runtime Lua namespace via
  `hyprctl eval` does.
- **Mouse, and why the overview lives in a submap**: the fork does not read mouse buttons on its own
  — it exposes a `select` action that inspects the tile under the pointer and expects a bind on the
  button (upstream README: `bind = , mouse_down, hyprexpo:expo, select`). Binding the *plain* left
  button globally is what broke quickshell here: Hyprland does not pass mouse binds through, so
  every left click stopped reaching the client and nothing in the bar reacted any more (2026-09-20).
  Upstream's answer is the overview submap: on open the plugin enters `hyprexpo` and resets it on
  close, so the binds inside it are live only while the overview is up.
  `files/gui/hypr/hyprland.lua` defines that submap with `hl.define_submap("hyprexpo", ...)` —
  arrows/return for the keyboard focus and confirm, `escape` to cancel, `mouse:272` for the tile
  under the cursor, the token keys for direct selection. Verified on 0.56.2: `hyprctl submap`
  reports `hyprexpo` while the overview is open and `default` after close, a click on a tile
  switches the workspace and closes the overview, and clicks outside the overview reach quickshell
  again. Without the submap a click on a tile does nothing at all — only `escape`, the right button
  and the number keys work (`number_key_mode = workspace` needs no bind). Tiles of *empty*
  workspaces are refused by the plugin itself (`selected workspace is empty`); with `skip_empty = 0`
  they are visible but not selectable. `hypr-expo select` is the same action from the shell, for
  scripts and binds outside the submap; it deliberately does not load the plugin.
- **Look**: `wallpaper_bg = 1` draws the monitor wallpaper behind the tiles. With the plugin's
  default (`0`) the whole overview is the flat `bg_col`, and since the windows here are dark and the
  tiles have `border_color` transparency, opening it read as a black screen with one thumbnail in it
  (measured: 79% of the screen within 1/255 of `bg_col`). The wallpaper, `gaps_out = 24` and a
  visible navy border (instead of `rgba(00000000)`) make the grid legible;
  `show_workspace_numbers = 1` labels each tile.
- **Gesture**: 3-finger swipe with `gesture_direction = "vertical"`; the horizontal 3-finger swipe
  stays with `hl.gesture()` (the scrolling tape), since Hyprland keys gestures per finger count +
  direction and one would shadow the other.
- **Panel entry points**: the workspace capsule in the bar and the IPC both funnel into
  `Services/Expo.qml` (`Quickshell.execDetached` of `hypr-expo toggle`, the same command as the
  bind): `Bar/Modules/WsIndicator.qml` toggles on click, and
  `quickshell ipc call globalIPC toggleOverview` exposes it to scripts and extra binds. The capsule
  sets `activateOnPress: true` (`Components/CapsuleButton.qml`): hovering the left module row
  reveals the pill capsule and slides the workspace capsule sideways, and a release-based tap is
  cancelled when the release lands outside the item — Qt's `TapHandler` insists on
  `parentContains(point)` at release under *every* `gesturePolicy` (qquicktaphandler.cpp,
  setPressed()), so the click was silently lost.

### HyprWindowShade (per-window / per-layer fragment shaders)

- **Build**: `modules/user/nix-maid/hyprland/overlay.nix` — nixpkgs has no
  `hyprlandPlugins.hyprwindowshade`, so it is built with nixpkgs' `mkHyprlandPlugin` helper. The rev
  is upstream's v0.26 release, cut for the 0.57 ABI family. Upstream ships a Makefile that links
  GLES/EGL/GL, hence `dontUseCmakeConfigure` + `libglvnd` + the dev output of `hyprland` on
  `PKG_CONFIG_PATH`.
- **Load + configure**: same load-then-push pattern as hyprexpo — the `hyprland.start` hook runs
  `hyprwindowshade-setup`, which `hyprctl plugin load`s `libHyprWindowShade.so` and pushes
  `files/gui/hypr/hyprwindowshade.lua` through `hyprctl eval`. The helper is in PATH, so the rules
  can be re-applied in a live session.
- **Shaders**: `files/gui/hypr/shaders/*.glsl`, linked into `~/.config/hypr/shaders`. GLSL ES 3.20
  with HyprShade's interface (`v_texcoord` / `tex` / `fragColor`) plus the plugin's per-frame
  uniforms (`is_active`, `surface_size`, `time`, `window_box`, …). Editing a shader takes effect on
  the next frame — no reload, no config change.
- **Command**: `shade` (`rust-pkgs/local-bin-system` (shade), i.e. `~/.local/bin/shade`) drives the
  plugin from the shell — `shade list`, `shade on [NAME]` (focused window; without NAME an fzf
  picker over the shader directory), `shade off`, `shade class CLASS [NAME]`,
  `shade layer NS [NAME]`, `shade reload`. It calls the plugin through `hyprctl eval` and swallows
  the spurious "expected a dispatcher" failure the plugin cannot avoid. No keybinds are bound on
  purpose: the effects are per-window and transitory, and the bar of SUPER+SHIFT is already full.
- **Shaders shipped**: `pixelate` and `dim_unfocused`. `hyprwindowshade.lua` attaches `pixelate` to
  the Telegram window while it is unfocused; `dim_unfocused` is *not* attached anywhere by default —
  it used to dim the terminals whenever they lost focus, and losing focus happens every time a
  scratchpad is pulled up, so the request was to drop that. It stays available per window via
  `shade on dim_unfocused`.
- **Verified** in a nested 0.56.2 instance: `classshader` on a window drops its unique colour count
  292 → 1; the rule from `hyprwindowshade.lua` leaves an unfocused window at 0.1445 mean luminance /
  0.237 saturation against 0.2356 / 0.496 focused — exactly the shader's 0.62 and 0.55 constants;
  `togglewindowshader` → `clear` measured the same way (unique colours 1649 → 778 → 1649).
  Keypresses themselves cannot be synthesised on this host: `wtype` delivers text to clients, but
  its virtual-keyboard modifier events do not match Hyprland binds (checked against a plain
  `exec_cmd` bind in a nested instance), so the binds are covered by registration
  (`hyprctl binds -j`) is not applicable any more: the binds were dropped in favour of the `shade`
  command, whose actions were measured the same way (`shade on crt` on a window changes its unique
  colour count and mean luminance, `shade off` restores them).

### hyprwinwrap (any window as wallpaper)

- **Build**: `modules/user/nix-maid/hyprland/overlay.nix` — nixpkgs has no
  `hyprlandPlugins.hyprwinwrap`, so it is built with nixpkgs' `mkHyprlandPlugin` helper. The rev is
  the commit upstream's `hyprpm.toml` pins for Hyprland 0.56.2 (`3b6e337b9e…`, 2026-09-10);
  `hyprwinwrap-hyprland-057.patch` carries the 0.57 port (window header moved, fields behind
  accessors, render context in `render.stage`, `commitWindow` gained `initialCommit`). hyprpm builds
  it with CMake and `install(TARGETS)` drops `libhyprwinwrap.so` into `$out/lib`, so no custom
  install phase is needed; Lua headers come from `lua5_5` (the interpreter Hyprland links — its
  `lua55.pc` is what the plugin's `pkg_search_module(lua55 …)` matches).
- **Load + configure**: same load-then-push pattern as hyprexpo — the `hyprland.start` hook runs
  `hyprwinwrap-setup`, which `hyprctl plugin load`s `libhyprwinwrap.so` and pushes
  `files/gui/hypr/hyprwinwrap.lua` through `hyprctl eval`. The helper is in PATH, so edited
  declarations can be re-applied in a live session. The load sits at the top of the handler, before
  the login branch: the plugin is passive until a matching window is mapped, and the config is
  parsed only once. The declarations cannot live in `hyprland.lua` itself — the plugin is loaded
  *after* that file is parsed, so `hl.plugin.hyprwinwrap` is nil while it runs.
- **Usage**:
  `hl.plugin.hyprwinwrap.window({ class = …, title = …, layer = …, pos_x = …, pos_y = …, size_x = …, size_y = … })`
  pins a window behind the desktop. `class`/`title` are exact matches (not regexes — find them with
  `hyprctl clients`), `pos_*`/`size_*` are screen percentages and `layer` orders several background
  windows. `hl.plugin.hyprwinwrap.focus("class-or-title")` toggles a background window forward.
  `files/gui/hypr/hyprwinwrap.lua` carries one active declaration — the looped waterfall window
  played by `wallpaper-video.service` (`features.gui.wallpaperVideo`, off by default: wl-daemon owns
  the background layer and a pinned window would cover its still image).
- **Patches**: `hyprwinwrap-lua-window-merge.patch` — upstream's `luaWindow()` only appends the spec
  to `gLuaSpecs` and leaves the merge into `gMergedSpecs` to the `config.reloaded` event — which a
  runtime `hyprctl eval` never fires; a real reload would not save it either, because the
  `config.preReload` handler clears `gLuaSpecs` before the merge runs. The patch calls
  `onConfigReloaded()` right after the append, which is what makes the pushed declarations take
  effect at all. `hyprwinwrap-hyprland-057.patch` is the 0.57 port; rebase both together with the
  rev.
- **Verified** (nested 0.56.2, patched build): the load + eval sequence adopted a
  `kitty --class window-bg` spawned after the eval — the client jumped from its default float (21,21
  486×486) to 0,0 on the full logical monitor, and `focus("window-bg")` toggled it without the "no
  background window matching" error. On the unpatched build the same sequence left the window
  untouched and `focus` failed: the eval-pushed spec never reached `gMergedSpecs`.

### HyprCapture (screenshots and screen recording)

- **Build**: `modules/user/nix-maid/hyprland/overlay.nix` — the plugin ships its own Nix recipe
  (`nix/package.nix`) and version-suffixed release tags; `v0.6.0-v0.57.0` is the tag cut for the
  0.57 ABI the compositor speaks, so the recipe is evaluated against this tree's `pkgs` from the
  pinned checkout (its `../cmake` and `./aec-sources.json` references resolve inside the store).
  Upstream's build also compiles the private gain-map HEIC codec (libultrahdr + patched libheif),
  the DTLN TFLite AEC runtime and the pinned models, and embeds `$out/bin/hyprcapture-ui` as the
  helper path (`HYPRCAPTURE_DEFAULT_HELPER_PATH`) — the plugin never resolves its helper through
  `PATH`. `lua5_5` is passed explicitly (the unversioned `lua` alias does not exist with
  `allowAliases = false`).
- **Load + configure**: the generated `hyprcapture-setup` helper `hyprctl plugin load`s
  `lib/libhyprcapture.so` and pushes `files/gui/hypr/hyprcapture.lua` through `hyprctl eval` (the
  same load-then-push pattern as hyprexpo). It is started by the `hyprcapture` user unit with
  `hyprland-session.target`, not from `hyprland.lua`: `PLUGIN_INIT` itself calls
  `HyprlandAPI::reloadConfig()` to register the `plugin.hyprcapture.*` keys, and a load issued while
  that file is still being parsed would re-enter the config parser mid-file. The binds in
  `hyprland.lua` are lazy functions, so they resolve `hl.plugin.hyprcapture` at press time. The
  helper is idempotent, logs to `$XDG_RUNTIME_DIR/hyprcapture-setup.log` and polls
  `hyprctl plugin list` for up to ~5 s — the same retry pattern as the other setup helpers, because
  a load issued while the compositor is still busy with the login transition does not stick.
- **Reload persistence**: a reload keeps the loaded plugin but re-registers its defaults, so the
  runtime push is lost; the guarded `hl.config` block at the top of `hyprland.lua` re-applies the
  keys on every parse (false on the first parse, when the plugin is not loaded yet). Keep its values
  in sync with `files/gui/hypr/hyprcapture.lua`.
- **Verified at install time** (2026-10-16, then-pinned Hyprland 0.56.2): the package built,
  `libhyprcapture.so` exports `pluginInit`/`pluginExit`/`pluginAPIVersion`, the embedded helper path
  points at the package's own `bin/hyprcapture-ui`. The 217 MiB closure (TFLite AEC runtime, DTLN
  models, gain-map HEIC codec) is not in the system image: the helper builds the flake attr
  `hyprcapture` on the first load after a clean/GC and pins it at
  `~/.local/state/nix-apps/hyprcapture`; the flake attr calls the same upstream recipe as the
  overlay (identical drvPath), so the on-demand build is the ABI-correct plugin. A nested-instance
  smoke test is not possible from the agent sandbox (no `/dev/dri` access — aquamarine's
  `CBackend::create()` fails there). The load itself was verified in the live session after the
  switch to generation 2154: `hyprcapture.service` exited 0
  (`$XDG_RUNTIME_DIR/hyprcapture-setup.log` logs `ok` twice), `hyprctl plugin list` reports
  HyprCapture 0.4.2, `hyprctl getoption plugin:hyprcapture:save_dir` prints the configured path with
  `set: true`, and one capture wrote an owner-only PNG (3840x2160, mode 600) into `~/pic/shots` with
  the plugin's filename template. Check a new session the same way: `hyprctl plugin list`, the
  option, then a capture.
- **Binds**: `SUPER+SHIFT+PRINT` calls `open_editor("region")` and `SUPER+CTRL+PRINT` calls
  `open_editor("window")` (annotation toolbar), both through lazy Lua functions that check
  `hl.plugin.hyprcapture` at press time. `SUPER+SHIFT+R` (fullscreen) and `SUPER+SHIFT+CTRL+R`
  (region) stay on the grim flow — `grim -l 0` for the fastest PNG compression, no cursor (`-c` is
  what includes it; HyprCapture saves its frozen frame with the pointer baked in and
  `include_cursor` is already false), `slurp` for the region, and both pipe the finished file into
  `wl-copy -t image/png < "$shot"` so the image itself lands on the clipboard immediately (Esc in
  `slurp` aborts the `&&` chain before `grim` runs, leaving both file directory and clipboard
  untouched). Recording stays on `screenrec` (`SUPER+SHIFT+V` / `SUPER+SHIFT+CTRL+V`);
  `record_toggle()` remains reachable from `hyprctl eval` if needed.
- **Configured keys**: the output directories (`save_dir` → `$XDG_PICTURES_DIR/shots`,
  `record_save_dir` → `$XDG_VIDEOS_DIR/recordings`) plus `screenshot_notification = false` and
  `show_thumbnail = false`. The directories keep the grim/screenrec paths and the `pic-*` helpers
  working; the two switches hand screenshot feedback back to the shell's own toast (below) instead
  of the plugin's own notification and result thumbnail. Recording status notifications stay on —
  the record binds use `screenrec`, not HyprCapture, so the thumbnail loss is theirs too.
- **Screenshot toast**: the `screenshot-toast.path` unit (`main.nix`) watches the shots directory
  and runs `screenshot-toast` (`rust-pkgs/local-bin-desktop (screenshot-toast)`), which forwards the
  newest file to `pic-info` → `pic-notify` → the shell's toast (pleamar's `toast` scene, which polls
  `$XDG_CACHE_HOME/pleamar/screenshot-event.json`; `pic-notify` also keeps writing the legacy
  `~/.cache/quickshell` pair, and falls back to `notify-send` only when neither shell answers its
  IPC). It is the *only* producer: no bind calls `pic-info` itself, so one capture yields one toast.
  `pic-notify` also unconditionally pipes the file path text into `wl-copy`, so the unit shadows
  `wl-copy` with a `true` symlink at the front of its own `PATH` — without that shadow, `pic-notify`
  overwrote the `image/png` selection the bind had just set (and previously overwrote clipboard with
  a text path on every shot). Both units set `StartLimitIntervalSec = 0`: directory `PathChanged`
  bursts (write/rename/delete in `shots/`) hit the default 5-per-10 s start limit on 2027-01-02 and
  left both `screenshot-toast.path` and `screenshot-toast.service` failed until manually restarted.
  `PathChanged` on a directory fires on directory mutations and file close-for-write, and writers
  grow the PNG in place (HyprCapture grew ~280 KB of a 5 MB capture across events) — so the script
  still waits for the PNG `IEND` trailer before announcing, otherwise the toast showed a
  half-decoded preview, a bogus size, and Copy/Open acted on a partial file. The script also ignores
  files older than ~20 s (a delete or rename triggers the directory watch too) and skips a file it
  already announced; the unit is session-scoped.

### Hymission (Mission Control overview)

- **Build**: upstream `gfhdhytghd/hymission` at d4b2f91f (0.12.1), pinned in nixos-pkgs and built
  with `mkHyprlandPlugin` against the pinned Hyprland 0.57.2. Its v0.12.1-v0.57.0 tag targets
  0.57.0, so bump to v0.13.0-v0.57.2 before using it again. Upstream ships CMake + a hyprpm
  manifest. The package builds the plugin module and the GTK4/libadwaita/gtk4-layer-shell search
  helper the plugin posix_spawns, and installs the helper into `$out/lib` next to `libhymission.so`
  because the plugin resolves `hymission-search-input` among its own siblings first (upstream's
  `install()` would put it in libexec). `-DBUILD_TESTING=OFF` skips the CTest suite (13 cases,
  several LD_PRELOADed against the Hyprland binary) — a development target, not a packaging one.
- **Why the helper**: without cmake in `nativeBuildInputs` its setup hook never claims
  `configurePhase` and the build falls back to "no configure script, doing nothing", so the
  derivation lists `cmake` and `pkg-config` explicitly instead of inheriting them.
- **Not loaded at session start**: `hymission-setup` stays in PATH but the start hook no longer
  calls it. GloView and Hymission both hook `IHyprRenderer::shouldRenderWindow`, Hyprland allows one
  hook per function, and GloView — which loads first — owns it. The second plugin cannot attach its
  hooks and paints nothing; Hymission reports that as "[hymission] surface pass hook attach failed"
  (measured live 2026-11-24: with GloView unloaded the same build opens its overview, with GloView
  loaded the notification appears). The two overviews are therefore mutually exclusive — loading
  Hymission by hand breaks GloView instead. A manual `hymission-setup` still polls for the plugin
  and pushes `files/gui/hypr/hymission.lua` (settings + three-finger vertical gesture).
- **Binds**: not bound any more — `SUPER+Tab`, `SUPER+SHIFT+Tab` and `SUPER+CTRL+Tab` now drive
  GloView (toggle / all workspaces / close) from `hyprland.lua`, where the calls are lazy closures
  because the plugin namespace does not exist while that file is parsed and `hyprctl dispatch`
  mangles plugin dispatchers in Lua config mode. `SUPER+Tab` used to be window cycling
  (`hl.dsp.window.cycle_next`) before it opened Mission Control.
- **Verified at install time** (2026-08-05, then-pinned Hyprland 0.56.2): the package built,
  `libhymission.so` exports `pluginInit`/`pluginExit`/`pluginAPIVersion`, the embedded API version
  string is `0.56.2`, the search helper resolves all its libraries and sits next to the module in
  `$out/lib` (the plugin's first lookup among its own siblings), the generated `hymission-setup`
  carries the plugin path, and a `BUILD_TESTING=ON` build passes upstream's whole suite: 13/13 CTest
  cases, including the two LD_PRELOAD contract probes that run against the real Hyprland binary
  (native framebuffer cast, snapshot HDR/CM range). `luac -p` parses both Lua files.
- **Not verified at runtime**: a nested instance is impossible from the agent sandbox (aquamarine's
  `CBackend::create()` fails there, same as for HyprCapture above), so nothing here proves the
  overview renders. The first live load is a first load: run `hymission-setup` in a session (it logs
  to `$XDG_RUNTIME_DIR/hymission-setup.log`) and check `hyprctl plugin list` plus
  `hyprctl getoption plugin:hymission:backdrop_blur` before trusting the binds.

## Testing a plugin without endangering the session

Plugins run inside the compositor, so a crashing one takes the whole session with it (that is how
the three 2026-09-17 crashes — `forwardLuaConfig` — happened). Test in a **nested instance**
instead. It needs its own runtime dir, otherwise Hyprland tries to reuse the parent's `wayland-1`
socket name and dies on `unable to lock lockfile`:

```
stand=/tmp/hpv-stand; mkdir -p "$stand/rt"; chmod 700 "$stand/rt"
ln -sf "$XDG_RUNTIME_DIR/$(basename "$(ls "$XDG_RUNTIME_DIR"/wayland-* | grep -v lock | head -1)")" \
       "$stand/rt/wayland-parent"
printf 'hl.config({ autogenerated = false })\n' > "$stand/stand.lua"
env -u HYPRLAND_INSTANCE_SIGNATURE XDG_RUNTIME_DIR="$stand/rt" WAYLAND_DISPLAY=wayland-parent \
    Hyprland -c "$stand/stand.lua" &

# in a second shell — the nested instance has its own socket + IPC socket:
export XDG_RUNTIME_DIR="$stand/rt"
export HYPRLAND_INSTANCE_SIGNATURE="$(ls -t "$stand/rt/hypr" | head -1)"
hyprctl plugin load /nix/store/…-hyprwinwrap/lib/libhyprwinwrap.so
hyprctl plugin list
```

Spawning windows inside the stand exercises the real render path:
`hyprctl eval 'hl.dispatch(hl.dsp.exec_cmd("kitty --class stand-glass"))'` (the legacy
`hyprctl dispatch exec …` form is only a deprecated shorthand in Lua mode).

## Session notes

- Hyprland autoreload stays off; reload manually via the keybinding.
- Hypr config is split under `files/gui/hypr/*` and linked via nix-maid.
- The bar's keyboard-layout capsule listens to Hyprland `keyboard-layout` events, prefers the
  `main: true` device, shows the current submap as an accent pictogram before the keyboard glyph and
  layout (e.g., `★ ⌨ en`), and uses `hyprctl switchxkblayout current next` on click. (It came from
  the Quickshell bar this one replaced; the behaviour is the same.)
- Swayimg is launched via `sx` (`rust-pkgs/local-bin-zsh-extra` (sx)): gallery mode, images sorted
  by ctime (newest first). Its window is tuned via Hyprland window rules (`pic-pseudo-fullscreen`).

## Source pins and updates

- The compositor (`pkgs.hyprland`) comes from nixpkgs (`modules/user/nix-maid/hyprland/overlay.nix`,
  consolidated from the former `modules/nix/hyprland.nix`); the dedicated `hyprland` flake input was
  removed (it had no functional references).
- `pkgs.hyprlandPlugins.hy3` comes from nixpkgs and is built by `mkHyprlandPlugin` against the same
  compositor revision the system ships; `hy3-setup` loads it at session start and
  `general:layout = "hy3"` in `files/gui/hypr/hyprland.lua` selects it. The dedicated `hy3` flake
  input is gone — its `.so` tracked a different Hyprland build and refused to load (audit
  2026-09-15).
- `xdg-desktop-portal-hyprland` is not pinned anymore: the former flake input (rev `08d99f72`, i.e.
  1.4.0) silently downgraded the nixpkgs package and burned ~160% CPU (event-loop busy spin, fixed
  upstream in 1.4.1 by #417 "core: fix loop hangup detection"). It now comes from nixpkgs (>=
  1.4.1); the input was removed (2026-09-29).
- Do not add `xdg-desktop-portal-hyprland` to `xdg.portal.extraPortals` — the package already
  provides the portal service when set as `portalPackage`.

How to update Hyprland (and hy3):

1. Hyprland itself bumps with nixpkgs (`tack update nixpkgs`).
1. `xdg-desktop-portal-hyprland` moves with nixpkgs — no companion pin to refresh.
1. Build the toplevel with `rom build ... -- --out-link result`, then activate it with
   `just agent-switch "$(readlink -f result)"`.
