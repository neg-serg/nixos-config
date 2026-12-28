{
  pkgs,
  lib,
  config,

  neg,
  ...
}:
let
  cfg = config.features.cli.yazi;
  tomlFormat = pkgs.formats.toml { };
  # ЙЦУКЕН table + generators (lib/ru-keys.nix via specialArgs.neg) — the only
  # source for Russian-layout duplicate binds in this file.
  ruKeys = neg.ruKeys;

  # yazi is opened from a keybind, not at session start, so its 41.3 MiB
  # exclusive closure is built on first use.
  onDemand = config.lib.neg.onDemand pkgs;

  settings = {
    plugin.prepend_previewers = [
      {
        mime = "application/bittorrent";
        run = "torrent-preview";
      }
      {
        url = "*.{djvu,djv}";
        run = "djvu-view";
      }
      {
        url = "*.cb[7rz]";
        run = "comicthumb";
      }
    ];
    mgr = {
      show_hidden = true;
    };
    opener.edit = [
      {
        run = "nvim %s";
        block = true;
      }
    ];
  };

  theme = {
    mgr = {
      cwd = {
        fg = "#367bbf";
      };
      find_keyword = {
        fg = "#FFFF7D";
        italic = true;
      };
      find_position = {
        fg = "#367bbf";
        bg = "reset";
        italic = true;
      };
      marker_copied = {
        fg = "#7DFF7E";
        bg = "#7DFF7E";
      }; # Green
      marker_cut = {
        fg = "#CF4F88";
        bg = "#CF4F88";
      }; # Red/Pink
      marker_selected = {
        fg = "#367bbf";
        bg = "#367bbf";
      }; # Blue
      border_style = {
        fg = "#3D3D3D";
      };
      border_symbol = "│";
    };
    tabs = {
      active = {
        fg = "#000000";
        bg = "#367bbf";
      };
      inactive = {
        fg = "#6C7E96";
        bg = "#000000";
      };
    };
    mode = {
      normal_main = {
        fg = "#000000";
        bg = "#367bbf";
        bold = true;
      }; # Blue
      normal_alt = {
        fg = "#367bbf";
        bg = "#000000";
      };
      select_main = {
        fg = "#000000";
        bg = "#98d3cb";
        bold = true;
      }; # Teal
      select_alt = {
        fg = "#98d3cb";
        bg = "#000000";
      };
      unset_main = {
        fg = "#000000";
        bg = "#f274bc";
        bold = true;
      }; # Pink
      unset_alt = {
        fg = "#f274bc";
        bg = "#000000";
      };
    };
    indicator = {
      current = {
        fg = "#367bbf";
        bg = "#000000";
        reversed = false;
      };
      preview = {
        underline = true;
      };
    };
    status = {
      sep_left = {
        open = "";
        close = "";
      };
      sep_right = {
        open = "";
        close = "";
      };
      progress_label = {
        fg = "#ffffff";
        bold = true;
      };
      progress_normal = {
        fg = "#367bbf";
        bg = "#000000";
      };
      progress_error = {
        fg = "#CF4F88";
        bg = "#000000";
      };
      perm_type = {
        fg = "#367bbf";
      };
      perm_read = {
        fg = "#FFFF7D";
      }; # Yellow
      perm_write = {
        fg = "#CF4F88";
      }; # Red
      perm_exec = {
        fg = "#7DFF7E";
      }; # Green
    };
    input = {
      border = {
        fg = "#367bbf";
      };
      title = { };
      value = {
        fg = "#6C7E96";
      };
      selected = {
        bg = "#000000";
      };
    };
    pick = {
      border = {
        fg = "#98d3cb";
      };
      active = {
        fg = "#98d3cb";
      };
      inactive = {
        fg = "#6C7E96";
      };
    };
    tasks = {
      border = {
        fg = "#367bbf";
      };
      title = { };
      hovered = {
        fg = "#367bbf";
        underline = true;
      };
    };
    which = {
      cols = 3;
      mask = {
        bg = "#000000";
      };
      cand = {
        fg = "#98d3cb";
      };
      rest = {
        fg = "#6C7E96";
      };
      desc = {
        fg = "#367bbf";
      };
      separator = "  ";
      separator_style = {
        fg = "#3D3D3D";
      };
    };
    notify = {
      title_info = {
        fg = "#367bbf";
      };
      title_warn = {
        fg = "#FFC44E";
      };
      title_error = {
        fg = "#CF4F88";
      };
      icon_info = "ZE ";
      icon_warn = "ZE ";
      icon_error = "ZE ";
    };
    help = {
      chord = {
        fg = "#367bbf";
      };
      action = {
        fg = "#6C7E96";
      };
      hovered = {
        bg = "#000000";
        bold = true;
      };
    };
  };

  # Positional constructors for the keymap below: nixfmt keeps a three-name
  # `inherit` on one line, so each record costs one line instead of 6-8.
  yaziBind = on: run: desc: { inherit on run desc; };
  yaziBindNoDesc = on: run: { inherit on run; };
  keymap = {
    mgr.prepend_keymap = [
      # yazi's stock keymap stays in force except for the binds below. `<Esc>`,
      # `<C-a>`, `<C-b>`, `<C-f>` and `<C-s>` keep their stock meaning (escape/
      # clear, select all, page up/down, cancel search): they are too useful to
      # shadow, and the emacs-style additions use keys stock leaves free. The
      # `~` help inside yazi shows every desc below.
      (yaziBind [ "d" ] "yank --cut" "Cut selected files (stock x also cuts)")
      (yaziBind [ "D" ] "remove --force" "Trash selected files without confirmation")
      (yaziBind [ "X" ] "remove --permanently" "Delete selected files permanently")
      (yaziBind [ "g" "r" ] ''shell -- ya emit cd "$(git rev-parse --show-toplevel)"'' "Go to git root")
      (yaziBind [ "f" ] ''shell "$SHELL" --block'' "Open $SHELL here (stock filter is g f)")
      (yaziBind [ "g" "f" ] "filter --smart" "Filter files")
      (yaziBind [ "p" ] "plugin smart-paste" "Paste (into the hovered directory)")
      (yaziBind [ "g" "p" ] "plugin paste-to-select" "Reveal the file on the clipboard")
      (yaziBind [ "l" ] "plugin smart-enter" "Enter directory or open file (smart-enter)")
      (yaziBind [ "F" ] "plugin smart-filter" "Filter with auto-enter on a unique directory")
      (yaziBind [ "<C-q>" ] "close" "Close the current tab")
      # --- Emacs-style additions on keys stock yazi leaves free in the manager ---
      # Ctrl binds are layout-independent, so no RU duplicates are needed.
      (yaziBind [ "<C-n>" ] "arrow next" "Next file (emacs C-n)")
      (yaziBind [ "<C-p>" ] "arrow prev" "Previous file (emacs C-p)")
      (yaziBind [ "<C-e>" ] "arrow bottom" "Last file (emacs C-e)")
      (yaziBind [ "<C-y>" ] "plugin wl-clipboard" "Copy files to Wayland clipboard as file URIs")
      # --- Russian layout duplicates (ЙЦУКЕН) -------------------------------------
      # yazi matches keys by the produced char; latin-letter binds break under the
      # ru layout. Lowercase Cyrillic only (uppercase implies SHIFT, which the RU
      # layout reports differently). All duplicates are GENERATED from
      # lib/ru-keys.nix (single source of truth) — do not hand-edit the chars.
      # Table: lib/ru-keys.nix
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "j" ]) "arrow next")
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "k" ]) "arrow prev")
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "h" ]) "leave")
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "l" ]) "plugin smart-enter")
      (yaziBindNoDesc (ruKeys.mkRuKeys [
        "g"
        "g"
      ]) "arrow top")
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "d" ]) "yank --cut")
      (yaziBindNoDesc (ruKeys.mkRuKeys [
        "g"
        "r"
      ]) ''shell -- ya emit cd "$(git rev-parse --show-toplevel)"'')
      (yaziBindNoDesc (ruKeys.mkRuKeys [ "p" ]) "plugin smart-paste")
      (yaziBindNoDesc (ruKeys.mkRuKeys [
        "g"
        "p"
      ]) "plugin paste-to-select")
    ];
  };

  paste-to-select-plugin = ''
    local function entry()
      local runtime_dir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
      local tmp_path = runtime_dir .. "/yazi-paste-to-select.txt"
      os.execute("wl-paste --no-newline > " .. tmp_path)

      local file = io.open(tmp_path, "r")
      if not file then return end
      local raw = file:read("*a")
      file:close()
      os.remove(tmp_path)

      local line = raw:match("^[^\r\n]+")
      if not line or line == "" then return end

      if line:sub(1, 7) == "file://" then
        line = tostring(ya.percent_decode(line:sub(8)))
      end

      ya.emit("reveal", { Url(line) })
      ya.emit("open", { hovered = true })
    end

    return { entry = entry }
  '';

  yazi-plugins = pkgs.fetchFromGitHub {
    owner = "yazi-rs";
    repo = "plugins";
    rev = "6c71385af67c71cb3d62359e94077f2e940b15df";
    sha256 = "00a8frnvc815qbwf4afsn1ysmwlvqkikk6b7qa54x6l59vq37agr";
  };

  torrent-preview-src = pkgs.fetchFromGitHub {
    owner = "kirasok";
    repo = "torrent-preview.yazi";
    rev = "f46528243c458de3ffce38c44607d5a0cde67559";
    hash = "sha256-VhJvNRKHxVla4v2JJeSnP0MOMBFSm4k7gfqjrHOMVlo=";
  };

  # torrent-preview calls the removed ya.manager_emit when scrolling previews
  # (upstream main still has it); rewrite it to ya.emit at build time. init.lua
  # is a symlink to main.lua, so patch only the real file once.
  torrent-preview-plugin = pkgs.runCommand "torrent-preview-yazi-patched" { } ''
    mkdir -p $out
    cp -r ${torrent-preview-src}/. $out/
    chmod -R u+w $out
    substituteInPlace $out/main.lua \
      --replace-fail 'ya.manager_emit' 'ya.emit'
  '';

  djvu-view-plugin = pkgs.fetchFromGitHub {
    owner = "Shallow-Seek";
    repo = "djvu-view.yazi";
    rev = "f218aa6870dba2eb8f26cf7675be125a502aac50";
    hash = "sha256-isg1Pd7u3m+TjsPjEWRljTUvybaOJZuspaHUxJig6qw=";
  };

  comicthumb-plugin = pkgs.fetchFromGitHub {
    owner = "navysky12";
    repo = "comicthumb.yazi";
    rev = "fa398e831cab751223084a8dbaac21901b7c165f";
    hash = "sha256-FFPWdQxpyMyvIBJ8nR4v8EP56LDlatzxySCUwVwvGx8=";
  };

  convert-plugin = pkgs.fetchFromGitHub {
    owner = "xuannhat999";
    repo = "convert.yazi";
    rev = "1d37103650dce0886c89a15ffe38043e84419b4e";
    hash = "sha256-n8Bk1zEE2S3kNDl0RkmzceCynISrIcPB9qHTC3k9BPs=";
  };

  faster-piper-plugin = pkgs.fetchFromGitHub {
    owner = "alberti42";
    repo = "faster-piper.yazi";
    rev = "64adcc28fb17643f9c6ad36c366780a11da43105";
    hash = "sha256-oTISgTkX2RjAN5CYiK/YRaXKd5+/9fGobxtMsOR1Vqg=";
  };

  yatline-plugin = pkgs.fetchFromGitHub {
    owner = "imsi32";
    repo = "yatline.yazi";
    rev = "dc44b737791c07a8e2de54d8838cfe304853d780";
    hash = "sha256-U7MAZSc0iPiRvLZM8tKbNd749pblarB1Y48lH13uLuU=";
  };

  wl-clipboard-plugin = pkgs.fetchFromGitHub {
    owner = "joels-claude-bot";
    repo = "wl-clipboard.yazi";
    rev = "5b2f3dd261b585c4c1fbf18bcf141b989b9a099e";
    hash = "sha256-q+lFRkXIzlVsy5c03fscifcfKKko4DuLE1bTpKDL0Qo=";
  };
in
lib.mkIf (config.lib.neg.enabled "cli.yazi") (
  lib.mkMerge [
    {
      environment.systemPackages = [
        pkgs.transmission_4 # transmission-show for torrent previews
        pkgs.djvulibre # ddjvu renderer for DjVu previews
        (onDemand {
          name = "yazi";
          attr = "yazi";
          aliases = [ "ya" ];
        }) # terminal file manager, built on first use
      ];
    }
    (neg.mkHomeFiles {
      ".config/yazi/yazi.toml".source = tomlFormat.generate "yazi.toml" settings;
      ".config/yazi/theme.toml".source = tomlFormat.generate "theme.toml" theme;
      ".config/yazi/keymap.toml".source = tomlFormat.generate "keymap.toml" keymap;
      ".config/yazi/init.lua".text = ''require("smart-enter"):setup({ open_multi = true })'';
      ".config/yazi/plugins/torrent-preview.yazi".source = torrent-preview-plugin;
      ".config/yazi/plugins/djvu-view.yazi".source = djvu-view-plugin;
      ".config/yazi/plugins/comicthumb.yazi".source = comicthumb-plugin;
      ".config/yazi/plugins/convert.yazi".source = convert-plugin;
      ".config/yazi/plugins/faster-piper.yazi".source = faster-piper-plugin;
      ".config/yazi/plugins/yatline.yazi".source = yatline-plugin;
      ".config/yazi/plugins/wl-clipboard.yazi".source = wl-clipboard-plugin;
      ".config/yazi/plugins/smart-paste.yazi".source = "${yazi-plugins}/smart-paste.yazi";
      ".config/yazi/plugins/smart-enter.yazi".source = "${yazi-plugins}/smart-enter.yazi";
      ".config/yazi/plugins/smart-filter.yazi".source = "${yazi-plugins}/smart-filter.yazi";
      ".config/yazi/plugins/paste-to-select.yazi/main.lua".text = paste-to-select-plugin;
    })
  ]
)
