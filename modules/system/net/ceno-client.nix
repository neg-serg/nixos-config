{ lib, config, ... }:
{
  # Ceno/Ouinet P2P client (https://censorship.no/) — runs the official
  # equalitie/ceno-client container (ouinet client) via podman on a private
  # podman network: the HTTP proxy and the admin frontend are published to
  # 127.0.0.1 only (8077/8078), P2P is a published UDP port (28729). Node state
  # persists in the named volume "ceno" (/var/opt/ouinet in the container).
  #
  # Host networking is forced, not chosen: this kernel is built without
  # CONFIG_VETH, so netavark cannot create the veth pair for any podman bridge
  # network ("create veth pair: Netlink error: Operation not supported") and a
  # bridged container never starts. The mitigation available today is hardening
  # (no capabilities, no-new-privileges, read-only rootfs) and binding ouinet to
  # 127.0.0.1, which its defaults already do. The bridge layout is ready: its
  # prerequisite is the commented H24 section in modules/system/kernel/
  # overlay.config (CONFIG_VETH=m), which needs a kernel rebuild and a reboot.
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
      # Host network: no publish is possible (podman rejects -p in host mode),
      # and the client's own defaults put the proxy and the frontend on
      # 127.0.0.1, so the P2P UDP port is the only reachable one. Hardening is
      # safe for this image (verified 2026-12-05: the client starts and its
      # proxy answers HTTP 200 with all of these flags).
      extraOptions = [
        "--network=host"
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
        # Random by default; pinned so the firewall rule below matches the
        # port peers actually reach.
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

    # Inbound UDP for P2P seeding/bridging; with host networking this is the
    # only port the node opens to the network (the proxy and the frontend bind
    # loopback). TCP 8077/8078 stay closed.
    networking.firewall.allowedUDPPorts = [ 28729 ];
  };
}
