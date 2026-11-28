{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  # --- Config Sources ---
  shellFiles = config.lib.neg.path "files/shell";
  # Writable, instantly-applied counterparts of the sources above (live links
  # into the working copy — see lib/neg-helpers.nix `live`). The generated zsh
  # config keeps using the store copy above.
  shellFilesLive = config.lib.neg.live "files/shell";
  kittyConfLive = config.lib.neg.live "files/kitty";

  # --- Switchable terminal palette -------------------------------------------
  # files/shell/theme/{v1,v2} hold the two halves that change between variants:
  # the sixteen ANSI slots (kitty.conf) and the p10k colour variables
  # (prompt.zsh). files/kitty/theme.conf includes v1 as the default and then the
  # state link, .zshrc sources the same two prompt files — so the link alone
  # switches the look, with no rebuild. v1 is the table from before the
  # variants; v2 maps the slots onto the neg.nvim roles (see v2/kitty.conf).
  themeRoot = "${shellFilesLive}/theme";
  shellTheme = pkgs.writeShellScriptBin "shell-theme" (
    builtins.replaceStrings [ "@THEME_ROOT@" ] [ themeRoot ] (
      builtins.readFile (config.lib.neg.path "files/shell/theme/shell-theme.sh")
    )
  );

  # --- Inputrc ---
  inputrc = builtins.readFile (config.lib.neg.path "files/shell/inputrc");

  # --- Aliae Config ---
  aliaeConfig = import (config.lib.neg.path "lib/aliae.nix") {
    inherit lib pkgs;
    homeDir = config.lib.neg.homeDir;
  };

  # --- ZSH Config Generator ---
  # Git fsmonitor auto-enable for large repos (ported from legacy Salt 05-git.zsh)
  zshenvExtras = builtins.readFile (config.lib.neg.path "files/shell/zshenv-extras.zsh");
  zshConfigSource = pkgs.runCommandLocal "neg-zsh-config" { } (
    builtins.replaceStrings
      [ "@SHELLFILES@" "@ZINIT@" "@SYNTAX@" "@ZSHENVEXTRAS@" ]
      [ "${shellFiles}" "${pkgs.zinit}" "${pkgs.neg.zsh-native-syntax}" "${zshenvExtras}" ]
      (builtins.readFile ./zsh-config-source.sh)
  );

  # --- zsh-native-syntax theme ----------------------------------------------
  # files/shell/zsh-native-syntax/neg.ini is the single source of the theme: the
  # Rust engine reads ~/.config/zsh-native-syntax/theme.ini, which differs from
  # neg.ini only in the [paths] values (plus path-tilde) and the extra
  # [param-expansion] section. Materialised in the Nix store so ~/.config stays
  # the same read-only symlink it was when theme.ini was a second checked-in copy.
  zshNativeThemeText = builtins.toFile "theme.ini" (
    lib.replaceStrings
      [
        "path          = none"
        "pathseparator = #005faf"
        "path-to-dir   = #6c7e96,underline"
        "history-expansion    = #127978,bold"
      ]
      [
        "path          = #d1e5ff"
        "pathseparator = #005faf,bold"
        "path-to-dir   = #d1e5ff\npath-tilde    = #127a57,bold"
        "history-expansion    = #127978,bold\n\n[param-expansion]\nparamvar     = #367cb0\nparamoper    = #a47ead\nparamdefault = #a5c1e6"
      ]
      (builtins.readFile (shellFiles + "/zsh-native-syntax/neg.ini"))
  );

  zshNativeSyntaxTheme = pkgs.runCommandLocal "neg-zsh-native-syntax" { } ''
    mkdir -p $out
    cp ${zshNativeThemeText} $out/theme.ini
  '';

  # Kitty Scrollback Path (for session variable)
  nixKsbPath = "${pkgs.vimPlugins.kitty-scrollback-nvim}/python/kitty_scrollback_nvim.py";

  shellAliases = {
    ping = "mtr";
  };
in
{
  config = lib.mkMerge [
    {
      # NOTE: nix-maid creates symlinks to the nix store at these paths via
      # mkHomeFiles below.  Do NOT add systemd-tmpfiles 'd' rules here — they
      # will fail on every subsequent boot because nix-maid's symlinks persist
      # and tmpfiles cannot create directories on top of existing symlinks.

      # --- Interactive Shell Config (Bash) ---
      programs.bash = {
        enable = true;
        inherit shellAliases;
        interactiveShellInit = ''
          ${pkgs.nix-your-shell}/bin/nix-your-shell bash | source /dev/stdin # `nix` and `nix-shell` wrapper for shells other than `bash`

          if [[ -f ~/.config/dircolors/dircolors ]]; then
            eval "$(${pkgs.coreutils}/bin/dircolors -b ~/.config/dircolors/dircolors)" # GNU Core Utilities
          fi
          source ~/.config/bash/oh-my-posh.bash
        '';
      };

      environment.systemPackages = [
        pkgs.btop # Resource monitor (CPU, memory, disks, network)
        pkgs.cava # Console audio visualizer
        pkgs.kitty # GPU-accelerated terminal with ligatures and image support
        pkgs.mtr # Network diagnostic tool
        pkgs.oh-my-posh # Cross-shell prompt theme engine
        pkgs.zinit # Zsh plugin manager (zi)
        shellTheme # Terminal palette/prompt variant switch (v1/v2)
      ];

      environment.sessionVariables = {
        ZDOTDIR = "$HOME/.config/zsh";
        TERMINAL = "kitty";
        MANWIDTH = "80";
        GREP_COLOR = "37;45";
        GREP_COLORS = "ms=0;32:mc=1;33:sl=:cx=:fn=1;32:ln=1;36:bn=36:se=1;30";
        KITTY_KSB_NIX_PATH = nixKsbPath;
      };
    }

    (neg.mkHomeFiles {
      # --- General Shell Configs ---
      ".config/inputrc".text = inputrc;
      ".config/aliae/config.yaml".text = aliaeConfig;
      ".config/dircolors/dircolors".source = config.lib.neg.live "files/shell/dircolors/dircolors";
      ".config/zsh".source = zshConfigSource;
      ".config/bash/oh-my-posh.bash".source = "${shellFilesLive}/bash/oh-my-posh.bash";
      ".config/zsh-native-syntax".source = zshNativeSyntaxTheme;
      # v1 palette/prompt is the default half of the switchable pair; the state
      # link that `shell-theme` repoints sits next to it and is not managed.
      ".config/shell-theme/default".source = "${shellFilesLive}/theme/v1";
      # --- Terminal & Specific Shell Configs ---
      # kitty dir deployed as-is from files/kitty/ (live links: an edit lands
      # on the next config reload). The binds carry --allow-fallback so they
      # work under the ru layout without duplicate mappings.
      ".config/kitty/key.conf".source = "${kittyConfLive}/key.conf";
      ".config/kitty/font.conf".source = "${kittyConfLive}/font.conf";
      ".config/kitty/font_zoom.py".source = "${kittyConfLive}/font_zoom.py";

      ".config/kitty/kitty.conf".source = "${kittyConfLive}/kitty.conf";
      ".config/kitty/mouse.conf".source = "${kittyConfLive}/mouse.conf";
      ".config/kitty/scroll_mark.py".source = "${kittyConfLive}/scroll_mark.py";
      ".config/kitty/search.py".source = "${kittyConfLive}/search.py";
      ".config/kitty/tab_bar.py".source = "${kittyConfLive}/tab_bar.py";
      ".config/kitty/tab.conf".source = "${kittyConfLive}/tab.conf";
      ".config/kitty/theme.conf".source = "${kittyConfLive}/theme.conf";
      # Kitty session for the teardown scratchpad (btop + live kernel log tabs),
      # referenced by the M4+d bind in files/gui/hypr/hyprland.lua.
      ".config/kitty/teardown.session".source = "${kittyConfLive}/teardown.session";
    })
  ];
}
