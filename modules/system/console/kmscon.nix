# kmscon: a userspace VT console on KMS/DRM. The NixOS module aliases autovt@ to
# kmsconvt@, so logind paints tty2-tty6 with kmscon instead of the in-kernel
# console. tty1 stays greetd's (a console there would fight it for DRM master);
# tty8 and tty10-tty16 stay the journal viewers', which need the kernel console.
{ config, lib, ... }:
let
  inherit (lib) mkForce mkIf;
  cfg = config.features.system.kmscon;
in
{
  config = mkIf cfg.enable {
    services.kmscon = {
      enable = true;

      config = {
        hwaccel = true; # GL/GBM (drm3d+gltex); drm2d is the internal fallback
        # kmscon's default picks the last DRM_MODE_TYPE_PREFERRED mode, and this
        # panel advertises both 4K240 and 4K60 as preferred, so the VT stayed at
        # 60 Hz. Force the mode the compositor runs; the kernel's vrefresh for
        # the 239.99 Hz mode is 240 and kmscon matches that integer exactly.
        mode = "[DP-2]3840x2160@240";
        font-name = "Iosevka Medium";
        font-size = 24;

        # kmscon's built-in palette is not the shell theme. Mirror the 16 ANSI
        # slots of files/shell/theme/v1/kitty.conf (hex converted to the r,g,b
        # bytes kmscon parses); the custom 256-colour ladder, selection and
        # cursor colours from files/kitty/theme.conf have no kmscon equivalent.
        palette = "custom";
        palette-black = "2,2,2";
        palette-red = "138,47,88";
        palette-green = "40,115,115";
        palette-yellow = "145,78,137";
        palette-blue = "57,85,115";
        palette-magenta = "94,70,140";
        palette-cyan = "49,101,140";
        palette-light-grey = "137,156,161";
        palette-dark-grey = "61,61,61";
        palette-light-red = "207,79,136";
        palette-light-green = "83,166,166";
        palette-light-yellow = "191,133,204";
        palette-light-blue = "71,122,179";
        palette-light-magenta = "126,98,179";
        palette-light-cyan = "96,150,191";
        palette-white = "97,114,135";
        palette-foreground = "108,126,150";
        palette-background = "0,0,0";
        # Same layout pair as the compositor (files/gui/hypr/hyprland.lua,
        # kb_layout = "us,ru"). The compositor switches with a Hyprland bind;
        # the console gets these two XKB toggles instead.
        xkb-layout = "us,ru";
        xkb-options = "grp:alt_shift_toggle,grp:win_space_toggle";
        # 50 ms (20 cps) is sluggish for a terminal; match the compositor's
        # kb_repeat_delay/kb_repeat_rate (250 ms / 28 ms).
        xkb-repeat-delay = 250;
        xkb-repeat-rate = 30;

        # kmscon's own TERM name is unknown to remote hosts; xterm-256color is
        # understood everywhere and keeps 256 colours.
        term = "xterm-256color";
        # 1000 lines is barely one screen; 10k is cheap at the 4K auto font.
        sb-size = 10000;

        # Without this flag kmscon leaves the Ctrl+Super session grabs dead.
        # Grabs: Shift+PgUp/PgDn and Shift+Up/Down scroll, Ctrl+= / Ctrl+- zoom,
        # Ctrl+Super+Left/Right switch sessions (Enter opens, Backspace closes),
        # Ctrl+Alt+F1..F12 switch VTs, Alt+Shift and Super+Space toggle us/ru.
        session-control = true;

        # The default zoom-in grab is <Ctrl>Plus, but the grab matcher compares
        # the modifier set exactly: on a US layout plus requires Shift, so
        # Ctrl+Shift+= never matches. Use the unshifted equal and the keypad plus.
        grab-zoom-in = "<Ctrl>equal,<Ctrl>KP_Add";
        grab-zoom-out = "<Ctrl>minus,<Ctrl>KP_Subtract";
      };
    };

    # kmsconvt@ carries OnFailure=getty@%i.service, but the module masks
    # getty@.service, which would make that safety net dead: a kmscon that
    # cannot start would leave the VT with nothing on it. Nothing else pulls
    # getty@ in on this host — getty.target wants no instance while a display
    # manager is enabled, and logind's autovt@ alias resolves to kmsconvt@ —
    # so unmasking it only arms the fallback.
    systemd.suppressedSystemUnits = mkForce [ ];
  };
}
