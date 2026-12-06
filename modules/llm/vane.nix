# Module: llm/vane
# Purpose: Vane (formerly Perplexica) — a self-hosted, Perplexity-style AI answer
#          engine that returns cited answers from live web search. Runs fully
#          local on the existing ollama service (no API keys, no cloud), so it
#          is a drop-in replacement for the paid Perplexity tier for the LAN.
#
# Key options: services.vane.enable (default: off).
# Gating:      requires the "llm" domain (config.lib.neg.enabled "llm") — the
#              same master switch that already gates modules/llm/ollama.nix.
#
# Runtime model: Vane has no nixpkgs package, so it is deployed as a container.
# trantor runs containers rootless under the `neg` user session (podman/libpod
# scopes), NOT as root systemd services. ollama is the exception because nixpkgs
# ships it natively. To stay inside the repo's existing container runtime, Vane
# is a neg *user* systemd unit that drives `podman run` — it starts with the
# neg session.
#
# Unverified / needs a live pull-test before enabling (see rollout notes in the
# module header of hosts/trantor or docs):
#   1. image name/tag  : "itzcrazykns1337/vane:latest" — the 2026 rebrand of
#      ItzCrazyKns/Perplexica is claimed to be a single container bundling the
#      UI + API + a private SearXNG (no separate searxng service needed).
#   2. web port        : claimed 3000 (verify against the real image EXPOSE).
#   3. ollama reach    : host ollama binds 127.0.0.1:11434 only. pasta maps one
#      guest address onto the host loopback (`--map-host-loopback`), so the
#      container reaches it as 10.213.0.1:11434 without the host opening the API
#      on any interface. The mapped address must be a *private* IP literal:
#      ollama's DNS-rebinding guard (server/routes.go, allowedHost) runs only for
#      loopback binds and accepts loopback, private and unspecified addresses,
#      while link-local 169.254.x is rejected — measured 2026-12-05, 169.254.1.3
#      answered 403 and 10.213.0.1 answered 200.
#
# One-time (admin, not per-end-user): the first launch shows a Setup Wizard to
# pick the Ollama provider + model. There is NO built-in multi-user login — this
# module is intentionally LAN-only and unauthenticated (matches the chosen
# deployment: trusted home network behind adguard/unbound).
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
      # Fully-qualified: no unqualified-search registries are configured on
      # trantor (see /etc/containers/registries.conf), so a bare short-name fails
      # with "did not resolve to an alias".
      #
      # Tag *and* digest: `:latest` is a floating reference, so a pull on any
      # other day installs different code with the same name. The digest is what
      # actually runs; the tag stays for humans. Bump both together:
      #   podman manifest inspect docker.io/itzcrazykns1337/vane:latest \
      #     | jq -r .digest
      # then `podman rm -f vane` and restart the unit — the existing container
      # keeps the old image otherwise.
      #
      # The digest is the one of the image already in the local store
      # (`podman image inspect --format '{{.RepoDigests}}'`). A digest podman
      # does not know locally forces a full manifest fetch before the container
      # starts; on 2026-12-05 that turned a routine restart into an 8.8 GB pull
      # that blocked the unit for minutes. Keep this in step with the store.
      default = "docker.io/itzcrazykns1337/vane:latest@sha256:0b61bf0d4470e9f2a9c71f794b72fab6e5a612177172770684c158a461f6896e";
      description = "OCI image (single container: UI + API + private SearXNG).";
    };
    port = lib.mkOption {
      type = lib.types.port;
      # 3000 is taken by AdGuard Home (bound 127.0.0.1) on this host, so Vane
      # listens on a free port. Published on loopback only: the LAN reaches the
      # UI through Caddy (features.net.caddy, https://192.168.0.10:8443).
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
      # real host address: ollama listens on 127.0.0.1 only. It is a private
      # literal because ollama's host guard rejects link-local ones.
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
    # Vane as a rootless podman container in the neg user session.
    systemd.user.services.vane = config.lib.neg.systemdUser.mkUserService {
      presets = [
        "defaultWanted"
        "restartOnFailure"
      ];
      description = "Vane (Perplexica) self-hosted AI search engine";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        # Reuse the container that already exists: `podman run --replace --rm`
        # recreated it on every login (~10 s in blame). The container lives
        # between sessions (it stops together with the unit), so usually
        # `podman start -a` is enough. To refresh the image: bump the digest in
        # the `image` option, `podman rm -f vane` and restart the unit.
        ExecStart = "${pkgs.writeShellScript "vane-run" ''
          set -euo pipefail
          # Rootless podman maps the subuid range through setuid helpers and fails
          # the whole run with "newuidmap: executable file not found in $PATH" when
          # they are not on PATH. The user manager's PATH does not carry
          # /run/wrappers/bin, so bring it in here instead of widening the default
          # environment of every user service.
          export PATH=/run/wrappers/bin:$PATH
          podman=${lib.getExe config.virtualisation.podman.package}
          layout=loopback-pasta
          if "$podman" container exists vane; then
            # Reuse only a container built by this layout: the network mode and
            # the capability set are fixed at creation time, so an older
            # container (0.0.0.0 publish, bare --cap-drop=ALL that killed the
            # bundled SearXNG's sudo) would keep working badly forever. The env
            # marker is the cheap, exact witness; the port check catches a
            # container that has the marker but no loopback publish.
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
          # The data path is container-internal, so it cannot be derived from
          # the host home; the marker keeps the absolute-home rule quiet.
          data_mount=/home/vane/data # allow-absolute-home: container-internal path
          # pasta, not the default bridge: the mapping below is what lets the
          # container reach ollama on the host's loopback. The bundled SearXNG
          # still runs in its own network namespace, so it is not exposed on the
          # host the way host networking would expose it.
          #
          # The entrypoint starts SearXNG with `sudo -u searxng`, and
          # no-new-privileges forbids re-gaining privileges from a setuid
          # binary, so those caps must survive the drop. Measured: with a bare
          # --cap-drop=ALL the search backend never starts ("sudo: setresuid
          # ... Operation not permitted") and the UI silently loses search.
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

    # No firewall entry: the UI is published on loopback and Caddy is the only
    # LAN path (features.net.caddy vhost "vane" on 8443).
  };

}
