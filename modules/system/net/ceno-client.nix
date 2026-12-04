{ lib, config, ... }:
{
  # Ceno/Ouinet P2P client (https://censorship.no/) — runs the official
  # equalitie/ceno-client container (ouinet client) via podman on a private
  # podman network: the HTTP proxy and the admin frontend are published to
  # 127.0.0.1 only (8077/8078), P2P is a published UDP port (28729). Node state
  # persists in the named volume "ceno" (/var/opt/ouinet in the container).
  #
  # Not host networking: with --network=host a compromised P2P node could reach
  # every loopback service on the machine (SearXNG, AdGuard UI, Transmission
  # RPC, llama-swap, whisper.cpp). ouinet binds 127.0.0.1 inside the container
  # by default, so bridging needs the explicit --listen-on-tcp/--front-end-ep
  # public endpoints and a pinned --udp-mux-port (default is a random port).
  config = lib.mkIf (config.lib.neg.enabled "net.ceno") {
    assertions = [
      {
        assertion = config.lib.neg.enabled "virt.docker";
        message = "features.net.ceno.enable requires features.virt.docker.enable = true (podman/docker-compat stack)";
      }
    ];

    virtualisation.oci-containers.containers.ceno-client = {
      image = "equalitie/ceno-client:v1.6.10@sha256:34ed486622e10906682f5bc02b4780f0f6a48234c1e462d64122a510c76b6576"; # Ouinet client (Ceno network node)
      autoStart = true;
      volumes = [ "ceno:/var/opt/ouinet" ]; # persistent node state (named volume)
      # Loopback publishes for the proxy and the frontend; the P2P port is the
      # only one reachable from the network, and only because peers must reach
      # it. Hardening is safe for this image (verified 2026-12-05: the client
      # starts and its proxy answers HTTP 200 with all of these flags).
      extraOptions = [
        "--publish" # HTTP proxy: localhost only
        "127.0.0.1:8077:8077"
        "--publish" # admin frontend: localhost only
        "127.0.0.1:8078:8078"
        "--publish" # P2P UDP mux: published, so peers can connect
        "28729:28729/udp"
        "--cap-drop=ALL" # no capabilities are needed by the client
        "--security-opt=no-new-privileges:true" # no setuid escalation from inside
        "--read-only" # image rootfs stays immutable
        "--tmpfs" # the client writes scratch files here
        "/tmp"
      ];
      # BEP5 bridge announcements need a reachable public address, and this
      # host has no global IPv6: every attempt fails with "Network is
      # unreachable" (~1.1k WARN/day). v1.6.10 has no per-message filter and
      # the global log-level would hide real warnings too, so disable the
      # announcer itself (documented client.conf key); the DHT entry cannot be
      # reached from here anyway. Re-enable if the host gets a public address.
      cmd = [
        "client"
        "--disable-bridge-announcement"
        # Defaults are 127.0.0.1 inside the container, which a published port
        # cannot reach: bind the container's own interfaces and let the publish
        # map decide what is exposed.
        "--listen-on-tcp"
        "0.0.0.0:8077"
        "--front-end-ep"
        "0.0.0.0:8078"
        # Random by default; pinned so the published UDP port is the P2P port.
        "--udp-mux-port"
        "28729"
      ];
      # ouinet-rs logs every metrics tick at DEBUG into the journal (~1.2k lines
      # per boot, all of it its own bookkeeping). INFO keeps the useful lines
      # (UPnP mapping, fetcher state).
      environment = {
        RUST_LOG = "info";
      };
    };

    # No firewall entry for 28729: podman publishes it and its own DNAT/FORWARD
    # rules accept the traffic, so a nixos-fw rule would only look like it
    # gated the port. TCP 8077/8078 are published to 127.0.0.1 above.
  };
}
