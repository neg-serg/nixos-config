{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.features.gui.vicinae;
  guiEnabled = config.lib.neg.enabled "gui";
  enabled = guiEnabled && cfg.enable;

  iconTheme = config.features.gui.iconTheme or "kora-pgrey";
  themeFileKitty = config.lib.neg.path "files/gui/vicinae-theme-kitty.toml";

  # Vicinae merges settings.json over built-in defaults.
  # Only keys set here override the defaults.
  vicinaeSettings = {
    terminal = "kitty";
    keybinding = "emacs";
    escape_key_behavior = "close_window";
    pop_on_backspace = true;
    pop_to_root_on_close = true;

    # core behavior
    # Vicinae only asks the compositor for an exclusive keyboard grab when this
    # is off: updateLayerShellProps() silently downgrades "exclusive" to
    # "on_demand" while close_on_focus_loss is on. An exclusive layer never
    # loses the keyboard while it is mapped, so focus-loss closing could not
    # fire anyway — Escape and the toggle bind are the ways out.
    close_on_focus_loss = false;
    activate_on_single_click = false;
    consider_preedit = true;
    # Tab/Shift+Tab wrap around the item list ends (ListNavigation wrap toggle)
    wrap_navigation = true;

    # telemetry + cache + encryption
    telemetry.system_info = false;
    pixmapCacheMb = 128;
    encryptSensitiveData = true;

    launcher_window = {
      size = {
        width = 920;
        height = 700;
      };
      client_side_decorations = {
        enabled = true;
        rounding = 4;
        border_width = 0;
        shadow_size = 8;
      };
      compact_mode = {
        enabled = true;
      };
      opacity = 0.92;
      material = "blur";
      layer_shell = {
        layer = "top";
        # `on_demand` leaves the keyboard with the previously focused window
        # until the user clicks the launcher, so Escape (and every typed key)
        # leaks to that window instead of reaching the search field. `exclusive`
        # is what a launcher needs: the surface takes the keyboard for as long
        # as it is mapped and Escape reaches vicinae. Upstream defaults to it
        # too; the known Hyprland caveat is mouse input on popups (action panel)
        # can misbehave, which is the price of not leaking keys.
        keyboard_interactivity = "exclusive";
      };
    };

    font.normal = {
      family = "Iosevka Quasi Medium"; # GUI face; the mono set stays for terminal
      size = 12;
    };
    font.rendering = "qt";

    theme = {
      dark = {
        name = "neg-kitty";
        icon_theme = iconTheme;
      };
      light = {
        name = "neg-dark";
        icon_theme = iconTheme;
      };
    };

    header = {
      height = 60;
    };
    footer = {
      height = 40;
    };

    # search
    search_files_in_root = true;
    favicon_service = "twenty";
    fallbacks = [
      "@neg/wl-switcher:wprandom"
      "@neg/wl-switcher:wpgrid"
      "files:search"
      "clipboard:history"
    ];
    indexingPaths = [ config.lib.neg.homeDir ];
    excludedIndexingPaths = [
      "${config.lib.neg.homeDir}/.cache"
      "${config.lib.neg.homeDir}/.local/share/Trash"
    ];

    # global shortcuts
    globalShortcuts = {
      toggle = "super+control+space";
    };
    input_server = {
      enabled = true;
    };

    # Flat keys — vicinae doesn't accept nested `action: { copy: … }`
    keybinds = {
      # C-p/C-b belong to the emacs set in the search bar (C-p = up, C-b =
      # char-left), so the filter and the action panel move to C-S-f / C-S-b —
      # window Shortcuts run before key events and would swallow the emacs keys.
      open-search-filter = "control+shift+F";
      open-settings = "control+,";
      toggle-action-panel = "control+shift+B";
      "action.copy" = "control+shift+C";
      "action.copy-name" = "control+shift+.";
      "action.copy-path" = "control+shift+,";
      "action.duplicate" = "control+D";
      "action.edit" = "control+E";
      "action.edit-secondary" = "control+shift+E";
      "action.new" = "control+N";
      "action.open" = "control+O";
      "action.pin" = "control+shift+P";
      "action.refresh" = "control+R";
      "action.remove" = "control+X";
      "action.save" = "control+S";
      # Item reordering in lists. The two move actions were unreachable (no
      # default combo and nothing bound them); the spellings are the ones the
      # upstream key table accepts — "control+shift+Up" would parse as an
      # unknown key and silently unbind the action.
      "action.move-up" = "control+shift+ARROWUP";
      "action.move-down" = "control+shift+ARROWDOWN";
    };
    providers = {
      "@neg/wl-switcher" = {
        preferences = {
          wallpaperPath = "~/pic/wl";
          transitionType = "random";
          transitionDuration = "0.5";
          transitionStep = "90";
          transitionFPS = "60";
          resize = "crop";
          upscale = "never";
          colorGenTool = "none";
          toggleVicinaeSetting = true;
          showImageDetails = true;
        };
      };
      system = {
        entrypoints = {
          browse-apps = {
            enabled = true;
          };
          run = {
            preferences = {
              default-action = "run-in-terminal";
            };
          };
        };
      };
      clipboard = {
        preferences = {
          monitoring = true;
          ignorePasswords = true;
          eraseOnStartup = false;
        };
      };
      files = {
        preferences = {
          autoIndexing = true;
        };
      };
      calculator = {
        preferences = {
          refreshRatesOnStartup = false;
        };
      };
      snippets = {
        preferences = {
          enabled = true;
          undo = true;
          keyDelay = "2";
          prePasteDelay = "0";
        };
      };
      power = {
        entrypoints = {
          lock = {
            preferences = {
              confirm = false;
            };
          };
          reboot = {
            preferences = {
              confirm = true;
            };
          };
          power-off = {
            preferences = {
              confirm = true;
            };
          };
        };
      };
    };

    favorites = [
      "clipboard:history"
      "system:run"
      "system:browse-apps"
    ];
  };

  themeFile = config.lib.neg.path "files/gui/vicinae-theme.toml";

  # Nix-managed overrides — read-only, imported by the writable settings.json
  nixOverridesFile = pkgs.writeText "vicinae-nix-overrides.json" (builtins.toJSON vicinaeSettings);

  # Bootstrap script: creates a writable settings.json that imports the nix overrides.
  # Run once via ExecStartPre; after that, vicinae owns the file for GUI changes.
in
{
  config = lib.mkIf enabled (
    lib.mkMerge [
      {
        environment.systemPackages = [
          pkgs.vicinae # Wayland-native app runner + window switcher
          pkgs.wl # Vulkan wallpaper daemon (used by wl-switcher extension)
          pkgs.wl-switcher # vicinae extension for wl wallpaper switching
          pkgs.wallhaven # vicinae extension for wallhaven wallpaper browsing
          pkgs.hyprwhspr # vicinae extension for hyprwhspr dictation control
          pkgs.skate # key-value store CLI (vicinae skate extension dep)
          # Wrapper: expose vicinae-browser-link from libexec to PATH
          (pkgs.writeShellScriptBin "vicinae-browser-link" ''
            exec ${pkgs.vicinae}/libexec/vicinae/vicinae-browser-link "$@"
          '')
        ];

        environment.etc."chromium/native-messaging-hosts/com.vicinae.vicinae.json".text = builtins.toJSON {
          name = "com.vicinae.vicinae";
          description = "Vicinae Native Messaging Host";
          path = "${pkgs.vicinae}/libexec/vicinae/vicinae-browser-link";
          type = "stdio";
          allowed_origins = [ "chrome-extension://chgfefjpcobfbnpmiokfjjaglahmnded/" ];
        };

        systemd.user.services.vicinae = {
          enable = true;
          description = "Vicinae - Wayland application runner and window switcher";
          partOf = [ "graphical-session.target" ];
          wantedBy = [ "graphical-session.target" ];
          after = [ "graphical-session.target" ];
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.vicinae} server";
            Restart = "always";
            RestartSec = 2;
            Environment = [
              "QT_QPA_PLATFORM=wayland"
              "WAYLAND_DISPLAY=wayland-1"
              "PATH=/run/current-system/sw/bin"
              # The aura extension hardcodes its default recorder path as
              # ~/src/emotion-diary, where the diary used to live; it now lives
              # under src/@main/@projects and the extension reads AURA_RECORD.
              # The recorder appends to the checkout's build/pending.js, the
              # queue the aura-diary unit links into its served tree.
              "AURA_RECORD=${config.lib.neg.homeDir}/src/@main/@projects/emotion-diary/scripts/aura-record.mjs"
            ];
          };
        };
      }

      (lib.mkIf cfg.manageConfig {
        # Deploy config via tmpfiles to user home — pure NixOS, no nix-maid.
        # Settings.json is NOT symlinked here — it's writable for vicinae GUI edits.
        # Instead, nix-overrides.json (read-only) is imported by settings.json.
        systemd.user.tmpfiles.rules = [
          # Extension symlinks from Nix store to user vicinae extensions dir
          "L+ %h/.local/share/vicinae/extensions/wallhaven - - - - ${pkgs.wallhaven}"
          "L+ %h/.local/share/vicinae/extensions/hyprwhspr - - - - ${pkgs.hyprwhspr}"
          "L+ %h/.local/share/vicinae/extensions/aura - - - - ${pkgs.aura}"
          "L+ %h/.local/share/vicinae/extensions/wl-switcher - - - - ${pkgs.wl-switcher}"
          # C (copy) for themes: writable copy (mode 0644) so "Open Theme File" works.
          # Won't overwrite user edits (source has epoch mtime, dest is newer).
          "C %h/.local/share/vicinae/themes/neg-dark.toml 0644 - - - ${themeFile}"
          "C %h/.local/share/vicinae/themes/neg-kitty.toml 0644 - - - ${themeFileKitty}"
          "L+ %h/.config/vicinae/nix-overrides.json - - - - ${nixOverridesFile}"
        ];
      })
    ]
  );
}
