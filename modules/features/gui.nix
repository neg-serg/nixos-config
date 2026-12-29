{
  lib,
  mkBool,
  mkOpt,
  ...
}:
{
  options.features.gui = {
    enable = mkBool "enable GUI stack (wayland/hyprland, qt, etc.)" true;
    qt.enable = mkBool "enable Qt integrations for GUI (hyprqt6engine, qt6ct fallback, hyprland-qt-*)" true;
    pleamar = {
      enable = mkBool "enable the pleamar shell at login" false;
    };
    # Looped video wallpaper (mpv in a hyprwinwrap-pinned window). Off by
    # default: wl-daemon owns the background layer, and a pinned full-screen
    # window covers it — the two wallpaper systems do not compose.
    # Submodule shape like every other flag: lib.neg.enabled reads
    # features.<path>.enable, and a flat mkBool made this one impossible to turn
    # on (x.enable or false swallowed the type error into false).
    wallpaperVideo = {
      enable = mkBool "enable the looped video wallpaper window (mpv + hyprwinwrap)" false;
    };
    # Swatch-deck wallpaper picker: the pleamar scene `picker`
    # (pleamar-config shells/picker/picker.plm) — a grid of the wallpaper folder's
    # cards, each with the colours matugen would dress the desktop in, opened on
    # M4+C+w. It is an on-demand unit, never a session scene: nothing runs until
    # the bind asks for the deck. wl-daemon keeps painting the background and the
    # deck hands it the chosen picture (`wl img {}`); everything else a new
    # wallpaper sets — the caches the theme pipeline and the login screen read,
    # matugen — is `pleamar-wallpaper-apply` (pleamar-config scripts/helpers).
    wallpaperPicker = {
      enable = mkBool "enable the wallpaper picker deck (pleamar scene `picker`)" false;
    };
    hdr.enable = mkBool "enable HDR support (env vars for DXVK, Gamescope, Wine)" false;
    hyprwhspr.enable = mkBool "enable hyprwhspr-rs (local whisper.cpp voice dictation for Hyprland)" false;
    hyprKdeconnect.enable = mkBool "enable hypr-kdeconnect-fix (RemoteDesktop portal backend feeding KDE Connect/Deskflow input into Hyprland's virtual-input protocols)" true;
    vicinae = {
      enable = mkBool "enable Vicinae (Wayland app runner + window switcher)" false;
      manageConfig = mkBool "let Nix manage vicinae theme/settings (disable for interactive config)" false;
    };
    atrium = {
      enable = mkBool "enable atrium (Wayland multiseat display manager)" false;
    };
    # sonda: a file manager whose search knows what the files hold (pleamar scene window,
    # EmbeddingGemma 2 on llama.cpp). The package is `pkgs.neg.sonda` from github:neg-serg/nixos-pkgs; the models arrive on first
    # `sonda setup` (865 MB into $XDG_DATA_HOME), see modules/user/nix-maid/gui/sonda.nix.
    sonda = {
      enable = mkBool "enable sonda (file manager searching files by content)" false;
    };
    # Retro phosphor kitty class `--class crt` (Consoleet Terminus, kitty-crt
    # launcher, Super+Ctrl+R). Installs font/config/launcher only; nothing opens
    # a window until invoked. Implemented in modules/user/nix-maid/gui/retro-term.nix.
    retroTerm = {
      enable = mkBool "enable the retro phosphor kitty window class (crt / kitty-crt)" true;
    };
    iconTheme = mkOpt lib.types.str "kora-pgrey" "Icon theme to apply system-wide (GTK + Qt).";
    gtkTheme = mkOpt (lib.types.enum [
      "neg-gtk"
      "Flight-Dark-GTK"
      "Andromeda"
      "Flat-Remix-GTK-Blue-Darkest"
      "Evangelion"
    ]) "neg-gtk" "GTK theme to apply system-wide.";
  };
}
