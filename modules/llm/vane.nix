# Vane (formerly Perplexica): self-hosted, Perplexity-style answer engine with
# cited answers from live web search, fully local on the existing ollama (no API
# keys, no cloud). No nixpkgs package, so it runs as a rootless podman container
# in the `neg` user session; gated on features.llm.enable.

# No multi-user login: LAN-only and unauthenticated on purpose, behind Caddy on
# a trusted home network. The first launch shows the Ollama setup wizard.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.services.vane;
in
{
  options.services.vane = {
    enable = lib.mkEnableOption "Vane (Perplexica) self-hosted AI search on the local ollama";
    image = lib.mkOption {
      type = lib.types.str;
      # Fully-qualified: no unqualified-search registry is configured on this
      # host, so a short name fails with "did not resolve to an alias".

      # Tag *and* digest: `:latest` floats, the digest is what runs. Bump both:
      #   podman manifest inspect docker.io/itzcrazykns1337/vane:latest | jq -r .digest
      # then `podman rm -f vane` and restart the unit, or the existing container
      # keeps the old image. Use a digest the local store knows — an unknown one
      # forces a full manifest fetch (8.8 GB, minutes) before it starts.
      default = "docker.io/itzcrazykns1337/vane:latest@sha256:0b61bf0d4470e9f2a9c71f794b72fab6e5a612177172770684c158a461f6896e";
      description = "OCI image (single container: UI + API + private SearXNG).";
    };
    port = lib.mkOption {
      type = lib.types.port;
      # 3000 is taken by AdGuard Home on this host. Published on loopback only:
      # the LAN reaches the UI through Caddy (https://192.168.0.10:8443).
      default = 3005;
      description = "Host port to publish the Vane web UI on (127.0.0.1 only).";
    };
    containerPort = lib.mkOption {
      type = lib.types.port;
      default = 3000;
      description = "Port the web UI listens on inside the container.";
    };
    ollamaUrl = lib.mkOption {
      type = lib.types.str;
      # 10.213.0.1 is the pasta address mapped to the host loopback below, not a
      # real host address. It must be a private literal: ollama's DNS-rebinding
      # guard accepts private addresses and rejects link-local (169.254.1.3 got
      # 403, 10.213.0.1 got 200).
      default = "http://10.213.0.1:11434";
      description = "Base URL of the local ollama service as seen from the container.";
    };
    embeddingModel = lib.mkOption {
      type = lib.types.str;
      default = "qwen3-embedding:latest";
      description = "Local ollama embedding model used for retrieval modes.";
    };
  };

  config = lib.mkIf (cfg.enable && config.lib.neg.enabled "llm") {
    systemd.user.services.vane = config.lib.neg.systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartOnFailure"
      ];
      description = "Vane (Perplexica) self-hosted AI search engine";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        # Reuse the existing container: `podman run --replace --rm` recreated it
        # on every login (~10 s in blame). It lives between sessions, so
        # `podman start -a` is usually enough. Refreshing the image means bumping
        # the digest, `podman rm -f vane` and a restart.
        ExecStart = "${pkgs.writeShellScript "vane-run" ''
          set -euo pipefail
          # Rootless podman maps the subuid range through setuid helpers; without
          # /run/wrappers/bin on PATH they fail with "newuidmap: executable file
          # not found in $PATH". The user manager's PATH lacks it, so add it here
          # rather than widening every user service.
          export PATH=/run/wrappers/bin:$PATH
          podman=${lib.getExe config.virtualisation.podman.package}
          layout=loopback-pasta
          if "$podman" container exists vane; then
            # Reuse only a container built by this layout: network mode and
            # capabilities are fixed at creation, so an older one (0.0.0.0
            # publish, bare --cap-drop=ALL that killed the bundled SearXNG's
            # sudo) would keep working badly forever. The env marker is the
            # witness; the port check catches a marker with no loopback publish.
            have_layout=$("$podman" inspect -f '{{range .Config.Env}}{{println .}}{{end}}' vane 2>/dev/null \
              | sed -n "s/^VANE_LAYOUT=//p" || true)
            host_ip=$("$podman" inspect -f \
              "{{with (index .HostConfig.PortBindings \"${toString cfg.containerPort}/tcp\")}}{{(index . 0).HostIp}}{{end}}" \
              vane 2>/dev/null || true)
            if [ "$have_layout" = "$layout" ] && [ "$host_ip" = "127.0.0.1" ]; then
              "$podman" start vane > /dev/null 2>&1 || true
              exec "$podman" attach vane
            fi
            "$podman" rm -f vane > /dev/null 2>&1 || true
          fi
          # Container-internal path, not derivable from the host home.
          data_mount=/home/vane/data # allow-absolute-home: container-internal path
          # pasta, not the default bridge: `--map-host-loopback` is what reaches
          # ollama on the host loopback, and the bundled SearXNG stays in its own
          # namespace instead of being exposed like host networking would.

          # The entrypoint starts SearXNG with `sudo -u searxng`, and
          # no-new-privileges forbids re-gaining privileges from a setuid binary,
          # so these caps must survive the drop: with a bare --cap-drop=ALL the
          # search backend never starts ("sudo: setresuid ... Operation not
          # permitted") and the UI silently loses search.
          exec "$podman" run --name vane \
            -p 127.0.0.1:${toString cfg.port}:${toString cfg.containerPort} \
            --network "pasta:--map-host-loopback=10.213.0.1" \
            --cap-drop=ALL \
            --cap-add=CHOWN \
            --cap-add=DAC_OVERRIDE \
            --cap-add=FOWNER \
            --cap-add=SETUID \
            --cap-add=SETGID \
            --security-opt=no-new-privileges=true \
            -e VANE_LAYOUT=$layout \
            -e OLLAMA_BASE_URL=${cfg.ollamaUrl} \
            -e OLLAMA_EMBEDDING_MODEL=${cfg.embeddingModel} \
            -v "vane-data:$data_mount" \
            ${cfg.image}
        ''}";
        RestartSec = 10;
        TimeoutStartSec = 300;
      };
    };

    # No firewall entry: the UI is on loopback and Caddy is the only LAN path
    # (vhost "vane" on 8443).
  };

}
