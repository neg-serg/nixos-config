{
  lib,
  config,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "torrent";

  # Headless magnet:/.torrent handler for the running transmission-daemon. The
  # installed transmission_4 package has no GUI desktop entry, so magnet links
  # otherwise have no handler at all. Adds via transmission-remote RPC and reports
  # the outcome with a desktop notification (exit non-zero on RPC failure).
  torrentAdd = pkgs.writeShellApplication {
    name = "torrent-add";
    runtimeInputs = [
      pkgs.transmission_4 # transmission-remote RPC client
      pkgs.libnotify # notify-send outcome notifications
      pkgs.coreutils # env for proxy var cleanup
    ];
    text = ''
      run_tr() {
        # Loopback RPC must never be routed through an inherited HTTP proxy.
        env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY -u all_proxy \
          -u LD_LIBRARY_PATH -u LD_PRELOAD \
          transmission-remote "$@"
      }

      failed=0
      for raw in "$@"; do
        target="$raw"
        label="$raw"
        case "$raw" in
          file://*)
            path="''${raw#file://}"
            printf -v target '%b' "''${path//%/\\x}"
            label="$target"
            ;;
          magnet:*dn=*)
            dn="''${raw#*dn=}"
            dn="''${dn%%&*}"
            dn="''${dn//+/ }"
            printf -v label '%b' "''${dn//%/\\x}"
            ;;
        esac
        label="''${label:0:120}"

        if out="$(run_tr -a "$target" 2>&1)"; then
          notify-send -a Transmission -i transmission "Torrent added" "$label" || true
        else
          notify-send -u critical -a Transmission -i transmission "Torrent add failed" "''${out:0:200}" || true
          printf 'torrent-add: failed to add %s: %s\n' "$target" "$out" >&2
          failed=1
        fi
      done
      exit "$failed"
    '';
  };

  packages = [
    pkgs.transmission_4 # primary BitTorrent client/daemon
    pkgs.rustmission # CLI Transmission client written in Rust
    pkgs.stig # TUI Transmission client with vi-style keybindings
    pkgs.tewi # Text-based client for Transmission/qBittorrent/Deluge daemons
    pkgs.curl # HTTP helper for tracker scripts
    pkgs.jq # parse Transmission RPC JSON responses
    torrentAdd # headless magnet:/.torrent handler for transmission-daemon
    (pkgs.makeDesktopItem {
      name = "transmission-add-torrent";
      desktopName = "Add torrent to Transmission";
      exec = "${lib.getExe torrentAdd} %U";
      icon = "transmission";
      categories = [
        "Network"
        "FileTransfer"
      ];
      mimeTypes = [
        "x-scheme-handler/magnet"
        "application/x-bittorrent"
      ];
    }) # .desktop registration for x-scheme-handler/magnet and application/x-bittorrent
  ];
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = lib.mkAfter packages;
  };
}
