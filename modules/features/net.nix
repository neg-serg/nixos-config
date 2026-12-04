{ mkBool, ... }:
{
  options.features.net = {
    wifi.enable = mkBool "enable Wi-Fi stack and management tools (iwd, wavemon, etc.)" false;
    proxy.enable = mkBool "enable Xray SOCKS5 proxy (127.0.0.1:10808)" false;
    nixDaemonProxy.enable = mkBool "route nix-daemon fetches (substituters, flake inputs) through the local SOCKS5 proxy" true;
    zapret2.enable = mkBool "enable Zapret2 DPI bypass via nfqueue (requires zapret2 package)" false;
    rknDomains.enable = mkBool "enable RKN domain blocklist fetcher with daily timer" false;
    netHealth.enable = mkBool "enable periodic network/DNS/zapret2 health check with self-heal (notifications only when features.net.ntfy is on)" false;
    # Self-hosted ntfy server (:2586) for LAN push notifications. net-health
    # and rollout-watch only post while this is on; the health check itself
    # keeps running either way.
    ntfy.enable = mkBool "enable the self-hosted ntfy push-notification server (LAN :2586)" false;
    ceno.enable = mkBool "enable Ceno/Ouinet P2P client (censorship-circumvention node, podman container)" false;
    bbrv3.enable = mkBool "enable TCP BBRv3 congestion control (kernel >= 6.18)" true;
    # HTTPS entry point for the web services that are bound to loopback: Caddy
    # terminates TLS with its own local CA (modules/system/net/caddy.nix).
    caddy.enable = mkBool "enable Caddy as the HTTPS entry point for loopback web services" false;
  };
}
