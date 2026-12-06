# Unity Hub / Unity CLI through the local SOCKS5 proxy.
#
# The Hub is not packaged here: it is installed by hand from the official .deb
# (`~/opt/unityhub`, started by `run-hub.sh`), and it keeps writing its own
# `unity` CLI to `~/.local/bin/unity`. This module adds proxy-aware launching:
# unityhub-proxy (the GUI), unity-proxy (the CLI) and a desktop entry for the Hub.

# Proxy environment variables are not enough: the Hub is Chromium (it ignores
# `http_proxy`/`https_proxy` on Linux) and the CLI ships its own network stack.
# Routing goes through the proxychains LD_PRELOAD hook, as in the Steam wrapper
# (modules/user/games/launchers.nix); the `proxychains4` launcher binary cannot
# serve because it looks for its library in /usr/lib and /lib64. The CLI also
# gets the `*_proxy` variables, and children inherit both mechanisms.

# The GUI needs a second layer: Chromium issues its connects without libc, so
# the hook never sees them (proved with `ss -tnp`), and the in-app auth window
# failed with ERR_CONNECTION_REFUSED. Hence --proxy-server in the launcher.

# One child needs an extra pin: Unity.Licensing.Client is .NET 7 and connects to
# proxychains' fake-DNS answer (224.0.0.1) as ::ffff:224.0.0.1, dying with
# ENETUNREACH ("[1500] Internal Client Error"); see the launcher comment.

# Endpoint: the sing-box SOCKS5 inbound of the `proxy` CLI on 127.0.0.1:10808,
# so this module is only meaningful with `features.net.proxy.enable`, which owns
# that service.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.features.dev.unity or { };
  enabled = (config.lib.neg.enabled "dev") && (cfg.enable or false);

  proxyHost = "127.0.0.1";
  proxyPort = 10808;
  proxyUrl = "socks5://${proxyHost}:${toString proxyPort}";
  preloadLib = "${pkgs.proxychains}/lib/libproxychains4.so";

  # A store path, not /etc/proxychains/proxychains.conf: that file belongs to
  # the Steam wrapper (`modules/user/games/launchers.nix`) and two modules
  # cannot define the same /etc path.
  proxychainsConf = pkgs.writeText "unity-proxychains.conf" ''
    strict_chain
    proxy_dns
    remote_dns_subnet 224
    tcp_read_time_out 15000
    tcp_connect_time_out 8000
    # Loopback stays direct: the SOCKS5 endpoint itself, Hub IPC and the
    # Unity license client sockets.
    localnet 127.0.0.0/255.0.0.0
    [ProxyList]
    socks5 ${proxyHost} ${toString proxyPort}
  '';
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      pkgs.proxychains # LD_PRELOAD hook that routes libc clients through SOCKS5

      (pkgs.writeShellScriptBin "unityhub-proxy" ''
        export PROXYCHAINS_CONF_FILE=${proxychainsConf}
        export PROXYCHAINS_QUIET_MODE=1
        export LD_PRELOAD=${preloadLib}''${LD_PRELOAD:+:$LD_PRELOAD}
        # The Hub spawns Unity.Licensing.Client (.NET 7) and it inherits this
        # environment. .NET opens dual-stack AF_INET6 sockets and connects to the
        # v4-mapped address even for an A record, so proxychains' fake-DNS answer
        # (224.0.0.1) reached the kernel as ::ffff:224.0.0.1 — multicast, i.e.
        # ENETUNREACH, which the Hub surfaced as "[1500] Internal Client Error:
        # Network is unreachable". Pin .NET to IPv4 sockets.
        export DOTNET_SYSTEM_NET_DISABLEIPV6=1
        # Chromium's network stack does not go through libc connect(), so the
        # in-app auth window ignored the hook and died with ERR_CONNECTION_REFUSED
        # (proved by ss: only the browser process, the CLI and Unity.Licensing had
        # sockets on 10808). --proxy-server routes the Electron network service;
        # SOCKS5 hostnames are resolved on the proxy side.
        exec "''${HOME}/opt/unityhub/run-hub.sh" --proxy-server="${proxyUrl}" "$@"
      '')

      (pkgs.writeShellScriptBin "unity-proxy" ''
        # The CLI is a Node single-file binary: Node ignores the *_proxy
        # variables on its own, so the CLI's own switch carries the endpoint
        # (--proxy / UNITY_PROXY, `unity --help`); the LD_PRELOAD hook covers
        # every code path that goes through libc instead.
        export UNITY_PROXY=${proxyUrl}
        export http_proxy=${proxyUrl} https_proxy=${proxyUrl} all_proxy=${proxyUrl}
        export HTTP_PROXY=${proxyUrl} HTTPS_PROXY=${proxyUrl} ALL_PROXY=${proxyUrl}
        export no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,127.0.0.1
        export PROXYCHAINS_CONF_FILE=${proxychainsConf}
        export PROXYCHAINS_QUIET_MODE=1
        export LD_PRELOAD=${preloadLib}''${LD_PRELOAD:+:$LD_PRELOAD}
        exec "''${HOME}/.local/bin/unity" "$@"
      '')

      (pkgs.makeDesktopItem {
        name = "unityhub-proxy";
        desktopName = "Unity Hub (via proxy)";
        comment = "Unity Hub launched through the local SOCKS5 proxy";
        exec = "unityhub-proxy %U";
        icon = "unityhub";
        categories = [ "Development" ];
        # hyprctl clients reports the Hub window as class "unityhub" (exactly, no
        # capital letters); the entry has to repeat that or the launcher icon and
        # the window are not associated.
        startupWMClass = "unityhub";
        mimeTypes = [ "x-scheme-handler/unityhub" ];
      })
    ];
  };
}
