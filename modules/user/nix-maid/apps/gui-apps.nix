{
  lib,
  neg,
  pkgs,
  config,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;

  # The on-demand launcher registers a GC root here on first run
  # (lib/on-demand-app.nix), so desktop icons have to be addressed under $HOME.
  # Pointing `icon` at the package's store path instead would pull the app's
  # whole closure into system-path — the one thing the launcher avoids.
  appRoot = "${config.lib.neg.homeDir}/.local/state/nix-apps";

  # Reads evdev through libinput, so it needs the user in `input`
  # (see modules/system/users.nix) and needs no X11/XWayland.
  showmethekey = onDemand {
    name = "showmethekey";
    attr = "showmethekey";
    binary = "showmethekey-gtk"; # GTK4 overlay; -cli only prints to stdout
  };

  # Flutter app whose main program is localsend_app; the launcher on PATH stays
  # `localsend`, matching the desktop entry below.
  localsend = onDemand {
    name = "localsend";
    attr = "localsend";
    binary = "localsend_app";
  };

  # Prebuilt Electron bundle repacked from the upstream AppImage.
  losslesscut = onDemand {
    name = "losslesscut";
    attr = "losslesscut-bin";
    binary = "losslesscut";
  };

  # RustGIS ships the GUI and a `rustgis-cli` companion in one output, so the
  # CLI rides the same GC root as an alias instead of a second build.
  rustgis = onDemand {
    name = "rustgis";
    attr = "rustgis";
    aliases = [ "rustgis-cli" ];
  };

  # Prebuilt Compose Desktop jar (github:neg-serg/nixos-pkgs); the wrapped JDK
  # and libvlc make the closure ~2 GiB, so it stays out of system-path.
  murglar = onDemand {
    name = "murglar";
    attr = "murglar";
  };
in
{
  config = lib.mkMerge [
    {
      # Packages
      environment.systemPackages = [
        # Galaxy Buds manager — ANC/EQ/touchpad/battery over RFCOMM/SPP.
        # The buds are normally handed to the Questyle dongle; this app needs
        # them paired with the PC's own adapter (see modules/system/kernel for
        # CONFIG_BT_RFCOMM, which this app depends on).
        (onDemand {
          name = "GalaxyBudsClient";
          attr = "galaxy-buds-client";
        }) # unofficial Galaxy Buds manager (ANC/EQ/touchpad), on demand
        (pkgs.makeDesktopItem {
          name = "GalaxyBudsClient";
          desktopName = "Galaxy Buds Client";
          exec = "GalaxyBudsClient";
          icon = "galaxy-buds-client";
          categories = [ "Settings" ];
        })
        (onDemand {
          name = "hyprshell";
          attr = "hyprshell";
        }) # GTK4 window switcher + app launcher for Hyprland (ex-hyprswitch)
        # Hyprland dialogs (hyprland-dialog/-welcome/-run/...) on hyprtoolkit;
        # replaced hyprland-qtutils, which ships the same binary names.
        pkgs.hyprland-guiutils # Hyprland GUI utilities (hyprtoolkit, ex-hyprland-qtutils)

        # On-screen keystrokes for demos and screen recordings; the overlay
        # itself is click-through and toggled from its own window.
        showmethekey
        (pkgs.makeDesktopItem {
          name = "showmethekey";
          desktopName = "Show Me The Key";
          comment = "Show the keys you type on screen (works on Wayland via libinput)";
          exec = "showmethekey";
          icon = "${appRoot}/showmethekey/share/icons/hicolor/128x128/apps/one.alynx.showmethekey.png";
          categories = [ "Utility" ];
        })

        # AirDrop-style transfer to phones and other PCs. 53317/tcp+udp is
        # accepted from private ranges on every interface (files/net/firewall-extra.sh),
        # so receiving works on any LAN, not just net1.
        localsend
        (pkgs.makeDesktopItem {
          name = "localsend";
          desktopName = "LocalSend";
          genericName = "File Transfer";
          comment = "Send files to phones and other computers on the local network";
          exec = "localsend %U";
          icon = "${appRoot}/localsend/share/icons/hicolor/512x512/apps/localsend.png";
          categories = [
            "Network"
            "FileTransfer"
          ];
          startupWMClass = "org.localsend.localsend_app";
        })

        # Lossless video/audio trimming (ffmpeg stream copy, no re-encode).
        losslesscut
        (pkgs.makeDesktopItem {
          name = "losslesscut";
          desktopName = "LosslessCut";
          genericName = "Lossless video/audio cutter";
          comment = "Cut and merge video/audio without re-encoding";
          exec = "losslesscut %F";
          icon = "${appRoot}/losslesscut/share/icons/losslesscut.png";
          categories = [
            "AudioVideo"
            "Video"
          ];
          mimeTypes = [
            "video/mp4"
            "video/x-matroska"
            "video/webm"
            "audio/mpeg"
            "audio/flac"
          ];
        })

        # Desktop GIS: maps, raster/vector datasets, geoprocessing and a CLI
        # (github:neg-serg/nixos-pkgs). On demand because the GUI binary alone is 122 MB.
        # Upstream's `application/x-rustgis-project` MIME definition travels
        # inside the on-demand root and therefore never lands on XDG_DATA_DIRS
        # (same caveat as apps/craft-apps.nix), so only standard GeoJSON gets a
        # handler; the `.rgis`/`.rgisx` globs stay unknown until the type is
        # registered system-wide.
        rustgis
        (pkgs.makeDesktopItem {
          name = "rustgis";
          desktopName = "RustGIS";
          genericName = "Geographic Information System";
          comment = "Make maps and analyse spatial data";
          exec = "rustgis %F";
          icon = "${appRoot}/rustgis/share/icons/hicolor/512x512/apps/rustgis.png";
          categories = [
            "Science"
            "Geography"
            "Education"
          ];
          mimeTypes = [
            "application/x-rustgis-project"
            "application/geo+json"
          ];
          startupWMClass = "org.rustgis.RustGIS";
        })

        # Music streaming and downloader (github:neg-serg/nixos-pkgs).
        # The package's own desktop entry and icon live inside the on-demand
        # root, so the host registers the entry and points at the rooted icon.
        murglar
        (pkgs.makeDesktopItem {
          name = "murglar";
          desktopName = "Murglar";
          genericName = "Music downloader";
          comment = "Music streaming and downloader";
          exec = "murglar %u";
          icon = "${appRoot}/murglar/share/icons/hicolor/512x512/apps/murglar.png";
          categories = [
            "AudioVideo"
            "Audio"
          ];
          mimeTypes = [ "x-scheme-handler/murglar" ];
          startupWMClass = "com-badmanners-murglar-client-desktop-MainKt";
        })

        # Barnes-Hut N-body gravity simulation on wgpu/Vulkan (github:neg-serg/nixos-pkgs).
        # ~79 MiB closure stays behind the on-demand root; upstream has no icon.
        (onDemand {
          name = "barnes-hut";
          attr = "barnes-hut";
        })
        (pkgs.makeDesktopItem {
          name = "barnes-hut";
          desktopName = "Barnes-Hut N-Body";
          genericName = "Gravity Simulation";
          comment = "Interactive N-body gravity simulation on Barnes-Hut trees";
          exec = "barnes-hut";
          icon = "applications-games";
          categories = [
            "Game"
            "Simulation"
          ];
        })
      ];

      # Receiving is handled by files/net/firewall-extra.sh rather than
      # programs.localsend: that module writes the *global* port lists, which
      # policy.nix clears with mkForce on this host, and it would open 53317 to
      # the whole internet instead of private sources only.
    }
    (neg.mkHomeFiles {
      # Handlr Config
      ".config/handlr/handlr.toml".text = ''
        enable_selector = false
        selector = "vicinae dmenu -p 'Open With: ❯>'"
      '';
    })
  ];
}
