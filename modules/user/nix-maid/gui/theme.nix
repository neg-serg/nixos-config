{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  alkano-aio = pkgs.callPackage ./alkano-aio.nix { };

  negGtk3Css = builtins.readFile (config.lib.neg.path "files/gui/neg-gtk3.css");
  negGtk4Css = builtins.readFile (config.lib.neg.path "files/gui/neg-gtk4.css");

  iconTheme = config.features.gui.iconTheme or "kora-pgrey";

  gtkThemeName = config.features.gui.gtkTheme or "neg-gtk";

  # The optional Evangelion theme ships both a GTK theme and a matching icon theme.
  evangelionTheme = pkgs.neg.evangelion-gtk-theme;

  # GTK4 sheet split: gtk.css is a stable @import wrapper, so a prefers-contrast
  # toggle re-reads the imported sheet from disk in running apps.
  gtk4SheetCss =
    if gtkThemeName == "neg-gtk" then
      negGtk4Css
    else if gtkThemeName == "Evangelion" then
      null
    else
      "/* neg-gtk palette disabled */\n";
  gtk4SheetFile =
    if gtk4SheetCss == null then
      "${evangelionTheme}/share/themes/Evangelion/gtk-4.0/gtk.css"
    else
      pkgs.writeText "gtk4-theme.css" gtk4SheetCss;
  gtk4SheetFingerprint = if gtk4SheetCss == null then "${evangelionTheme}" else gtk4SheetCss;

  # neg-gtk maps to adw-gtk3-dark for both toolkits: GTK3 loads adw-gtk3's
  # GTK3 port; libadwaita apps ignore gtk-theme-name and use their own Adwaita
  # sheet, while plain GTK4 apps load adw-gtk3's GTK4 copy (the libadwaita CSS
  # plus tweaks). One palette (files/gui/neg-gtk{3,4}.css) recolors both, and
  # the GTK4 :root variables override the tweaks' blue accent.
  realThemeName =
    {
      "neg-gtk" = "adw-gtk3-dark";
      "Flat-Remix-GTK-Blue-Darkest" = "adw-gtk3-dark";
    }
    .${gtkThemeName} or gtkThemeName;

  gtkThemePkg =
    {
      "neg-gtk" = pkgs.adw-gtk3;
      "Flat-Remix-GTK-Blue-Darkest" = pkgs.adw-gtk3;
      "Evangelion" = evangelionTheme;
      "Adwaita-dark" = pkgs.adw-gtk3;
    }
    .${gtkThemeName} or pkgs.adw-gtk3;

  # GTK Settings — use the real theme name so GTK finds the theme directory.
  # Settings are written per toolkit (no GTK_THEME session variable): GTK_THEME
  # overrides gtk-theme-name for all GTK versions at once, which would pin GTK3
  # to the GTK4 theme.
  gtk3Settings = {
    "gtk-application-prefer-dark-theme" = 1;
    "gtk-cursor-theme-name" = "Alkano-aio";
    "gtk-cursor-theme-size" = 23;
    "gtk-font-name" = "Iosevka 10";
    "gtk-icon-theme-name" = iconTheme;
    "gtk-theme-name" = realThemeName;
  };

  gtk4Settings = gtk3Settings;

  gtk3Ini = lib.generators.toINI { } { Settings = gtk3Settings; };
  gtk4Ini = lib.generators.toINI { } { Settings = gtk4Settings; };

  # GTK CSS override: neg.nvim colors for neg-gtk theme, else empty.
  # GTK3 and GTK4 get separate files: libadwaita exposes a different (much
  # larger) set of named colors than GTK3's Adwaita.
  gtk3Css = if gtkThemeName == "neg-gtk" then negGtk3Css else "/* @import 'colors.css'; */";
  gtk4Css = "@import url(\"gtk4-theme.css\");\n";

  # GSettings schemas for the whole session. This is not a GNOME session, so
  # nothing links the installed packages' `share/gsettings-schemas` into the
  # system profile and GSettings found no schemas at all: an unwrapped
  # GLib/GTK4 program (Vivaldi/Chromium is the visible one) silently fell back
  # to GtkSettings' defaults — icon theme "Adwaita" instead of Kora, no
  # prefer-dark, stock fonts. Vivaldi then drew every image in its downloads
  # panel with Adwaita's 16 px `image-x-generic` bitmap, upscaled and blurry.
  # GTK3 apps read `~/.config/gtk-3.0/settings.ini`, but GTK4 takes the theme
  # from `org.gnome.desktop.interface`, i.e. from GSettings/dconf, and needs
  # the schema present for that lookup to work.
  #
  # Two halves, because the two paths have different reach:
  #
  # - the system profile gets the desktop schemas through `pathsToLink`: every
  #   process already has `/run/current-system/sw/share` on XDG_DATA_DIRS, so
  #   this is live right after the generation is switched;
  # - the session variable below points at each package's own compiled
  #   database and also adds GTK's schemas (`org.gtk.Settings.*`), but it only
  #   reaches programs started after the next login.
  #
  # No merged directory: glib-compile-schemas reads the files in readdir order
  # and silently ignores a schema whose enum is defined in a file it has not
  # reached yet, so merging the packages' XML into one dir yields a database
  # that is missing half the schemas.
  gsettingsProfileSchemas = pkgs.runCommand "gsettings-profile-schemas" { } ''
    mkdir -p $out/share/glib-2.0
    ln -s ${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}/glib-2.0/schemas $out/share/glib-2.0/schemas
  '';

  # One colon-separated list: every package ships its own compiled database.
  gsettingsSchemaDir =
    lib.concatMapStringsSep ":" (p: "${p}/share/gsettings-schemas/${p.name}/glib-2.0/schemas")
      [
        pkgs.gsettings-desktop-schemas # org.gnome.desktop.interface (icon theme, dark mode)
        pkgs.gtk3 # org.gtk.Settings.* for GTK3
        pkgs.gtk4 # org.gtk.gtk4.Settings.* for GTK4
      ];

  themeFingerprint = builtins.hashString "sha256" (
    lib.concatStrings [
      negGtk3Css
      "\n"
      gtk4SheetFingerprint
      "\n"
      gtkThemeName
    ]
  );

  gsettings = "${pkgs.glib.bin}/bin/gsettings";

  # GTK4 loads ~/.config/gtk-4.0/gtk.css once, but a prefers-contrast change
  # makes it reparse the sheet and re-read @import targets. Toggling the
  # high-contrast GSettings key through the settings portal therefore refreshes
  # the palette file in running libadwaita/GTK4 apps; restore the old value.
  gtkRefresh = pkgs.writeShellScript "neg-gtk-refresh" ''
    set -u
    export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
    export GSETTINGS_SCHEMA_DIR="''${GSETTINGS_SCHEMA_DIR:-${gsettingsSchemaDir}}"
    export GIO_EXTRA_MODULES="''${GIO_EXTRA_MODULES:-${lib.getLib pkgs.dconf}/lib/gio/modules}"
    stamp=${lib.escapeShellArg "${config.lib.neg.homeDir}/.local/state/neg-gtk-theme.stamp"}
    current=${lib.escapeShellArg themeFingerprint}
    if [ "$(cat "$stamp" 2>/dev/null || true)" = "$current" ]; then
      exit 0
    fi
    sheet=${lib.escapeShellArg "${config.lib.neg.homeDir}/.config/gtk-4.0/gtk4-theme.css"}
    expected=${lib.escapeShellArg "${gtk4SheetFile}"}
    i=0
    while [ "$i" -lt 50 ] && [ "$(readlink -f "$sheet" 2>/dev/null || true)" != "$expected" ]; do
      sleep 0.2
      i=$((i + 1))
    done
    if [ "$(readlink -f "$sheet" 2>/dev/null || true)" != "$expected" ]; then
      exit 0
    fi
    old=$(${gsettings} get org.gnome.desktop.a11y.interface high-contrast 2>/dev/null || true)
    case "$old" in true|false) ;; *) old=false ;; esac
    if [ "$old" = true ]; then flip=false; else flip=true; fi
    if ! ${gsettings} set org.gnome.desktop.a11y.interface high-contrast "$flip" >/dev/null 2>&1; then
      exit 0
    fi
    sleep 0.2
    ${gsettings} set org.gnome.desktop.a11y.interface high-contrast "$old" >/dev/null 2>&1 || true
    mkdir -p "$(dirname "$stamp")" 2>/dev/null || true
    printf '%s\n' "$current" > "$stamp" 2>/dev/null || true
    exit 0
  '';
in
{
  config = lib.mkIf (config.lib.neg.enabled "gui") (
    lib.mkMerge [
      {
        # 1. Packages
        environment.systemPackages = [
          alkano-aio
          gtkThemePkg
          gsettingsProfileSchemas # desktop schemas on the profile's XDG_DATA_DIRS
          pkgs.gsettings-desktop-schemas # org.gnome.desktop.interface schemas (dconf + libadwaita dark mode)
          pkgs.kora-icon-theme # flat icon theme
          pkgs.neg.iosevka-neg.nerd-font # custom Iosevka Nerd Font for UI monospace
        ]
        ++ lib.optional (iconTheme == "Evangelion" && gtkThemeName != "Evangelion") evangelionTheme;

        # `gsettingsProfileSchemas` puts its compiled database at this prefix,
        # which the profile's XDG_DATA_DIRS entry already exposes.
        environment.pathsToLink = [ "/share/glib-2.0/schemas" ];

        # 2. Environment Variables
        environment.sessionVariables = {
          # See `gsettingsSchemaDir`: without this every unwrapped GTK4 app
          # (Vivaldi, zenity, …) reads GSettings defaults instead of dconf.
          GSETTINGS_SCHEMA_DIR = gsettingsSchemaDir;
          XCURSOR_THEME = "Alkano-aio";
          XCURSOR_SIZE = "23";
          HYPRCURSOR_THEME = "Alkano-aio";
          HYPRCURSOR_SIZE = "23";
        };

        fonts.fontconfig = {
          enable = true;
        };

        # dconf/GSettings — xdg-desktop-portal-gtk reads icon theme from here,
        # NOT from settings.ini (which only affects GTK apps directly).
        # color-scheme is what libadwaita apps actually use for dark mode.
        programs.dconf = {
          enable = true;
          profiles.user.databases = [
            {
              settings."org/gnome/desktop/interface" = {
                # Plain strings: the dconf module wraps them as GVariant "s".
                # Quotes added here would become part of the value, which
                # silently breaks enum keys such as color-scheme.
                icon-theme = iconTheme;
                gtk-theme = realThemeName;
                cursor-theme = "Alkano-aio";
                font-name = "Iosevka 10";
                # libadwaita reads dark mode from color-scheme, not from GTK_THEME.
                color-scheme = "prefer-dark";
              };
              # Lock every key this database declares. The user db is read before
              # the system one, so any per-user value silently shadows the block
              # above — how a stale `Papirus-Dark` from the removed FVWM decay rice
              # turned every icon into Adwaita's fallback. With `lockAll` the value
              # resolves from this db and a write is rejected with "non-writable
              # keys", so the theming cannot drift: switch themes through
              # `features.gui.iconTheme` / `gtkTheme`, not `dconf write` or a settings
              # GUI. Only these declared keys are locked; the user db stays writable
              # for application state (pwvucontrol, dockbarx, ...).
              lockAll = true;
            }
          ];
        };
      }
      # 3. GTK settings + CSS + gtkrc
      (neg.mkHomeFiles {
        ".config/gtk-3.0/settings.ini".text = gtk3Ini;
        ".config/gtk-3.0/gtk.css".text = gtk3Css;
        ".config/gtk-4.0/settings.ini".text = gtk4Ini;
        ".config/gtk-4.0/gtk.css".text = gtk4Css;
        ".config/gtk-4.0/gtk4-theme.css".source = gtk4SheetFile;

        ".config/gtk-2.0/gtkrc".text = ''
          gtk-theme-name="${realThemeName}"
          gtk-icon-theme-name="${iconTheme}"
          gtk-font-name="Iosevka 10"
          gtk-cursor-theme-name="Alkano-aio"
          gtk-cursor-theme-size=23
          gtk-application-prefer-dark-theme=1
        '';

        # KDE/Qt applications that use KDE's platform theme read the icon theme
        # from here, not from qt6ct or `QT_QPA_PLATFORMTHEME`; without the group
        # they resolve icons against hicolor/breeze and stop matching the session.
        # Managed (read-only) for the same reason as gtk-3.0/settings.ini and
        # kvantum.kvconfig: a `[Icons] Theme=` written by a settings tool would be
        # a second source of truth. The KFileDialog view state this file used to
        # hold is dropped on purpose — Qt dialogs are delegated to the portal
        # (`standard_dialogs=xdgdesktopportal`) and never read it.
        ".config/kdeglobals".text = ''
          [Icons]
          Theme=${iconTheme}
        '';
      })
      {
        # Runs after every nix-maid home activation (ExecStartPost), so the
        # palette symlink is already updated before the refresh trigger fires.
        systemd.user.services.maid-activation.serviceConfig.ExecStartPost = gtkRefresh;
      }
    ]
  );
}
