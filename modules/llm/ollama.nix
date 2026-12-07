# ollama keeps this store for the decision models (clef, clef-flash): they
# answer /v1/systemone only — a state plus typed questions in, probabilities
# back — and have no chat/completions, so neither can be a llama-swap slot.
# clef-flash: 12 GB on the card at 16k, 100% GPU, ~0.09 s warm per request.
# clef is 17.9 GB of weights, more than the card, and runs split CPU/GPU.
# noul (yes/no) is trustworthy on text and collapses to ~0.03 on images.
# Its 5m keep-alive holds that 12 GB against llama-swap: `ollama stop
# clef-flash` before a heavy tier needs the card (the game guard only knows
# llama-swap).

{
  config,
  lib,
  ...
}:
let
  enabled = config.lib.neg.enabled "llm";
in
{
  config = lib.mkIf enabled {
    services.ollama = {
      enable = lib.mkDefault true;
      # Loopback only. Containers do not reach this through a host interface:
      # vane's podman command maps a pasta address onto the host loopback
      # (`--map-host-loopback`), so nothing network-reachable answers here.
      host = lib.mkDefault "127.0.0.1";
      port = lib.mkDefault 11434;
      # RX 9070 XT (gfx1201): the pinned nixpkgs' ROCm ships those code
      # objects, so no HSA_OVERRIDE_GFX_VERSION is needed.
    };

    # registry.ollama.ai is flaky/blocked from this region, so model downloads
    # go through sing-box. `socks5://` is right here, unlike the nix-daemon
    # settings that need `socks5h://`: Go's net/http documents that it "treats
    # socks5 the same as socks5h", i.e. the proxy resolves the name
    # (go1.26.7 src/net/http/transport.go, Transport.Proxy).
    systemd.services.ollama.environment = {
      HTTPS_PROXY = "socks5://127.0.0.1:10808";
      ALL_PROXY = "socks5://127.0.0.1:10808";
      # Cloudflare R2 (the blob CDN every manifest points at) must use the same
      # proxy: direct pulls stalled on TLS handshakes against
      # `*.r2.cloudflarestorage.com`, while the proxy answers them at once. The
      # old exception that assumed sing-box could not carry R2 only broke pulls.
      NO_PROXY = "127.0.0.1,localhost,0.0.0.0,::1";

      # 16 GB card: one resident model, 32k default context, q8_0 KV so qwen3:8b
      # runs fully on the GPU (~11 GB) instead of spilling to CPU.
      # OLLAMA_CONTEXT_LENGTH is a per-request default; a client may pass less.
      # The 5m keep-alive keeps chat/vision warm but frees VRAM before Proton
      # games need it (UE5 at 4K+Lumen wants 6+ GB, or it spills into GTT and
      # stutters). Escape hatch: `ollama stop qwen3:8b-q8_0` before gaming.
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_MAX_LOADED_MODELS = "1";
      OLLAMA_CONTEXT_LENGTH = "32768";
      OLLAMA_KV_CACHE_TYPE = "q8_0";
      OLLAMA_KEEP_ALIVE = "5m";
    };

    # The bundled llama.cpp server logs every idle slot operation at INFO
    # (~13.6k lines/day), enough to trip journald's RateLimitBurst, so cap the
    # journal at warning. LogLevelMax only works on system units: journald reads
    # a file the user manager cannot write.

    # Pruning the model store: /zero/ai/ollama/manifests keeps 0700 dirs owned
    # by the `ollama` user, so a scan by anyone else skips them and reports
    # their blobs as dangling. Remove with `ollama rm`, or prune as that user.
    systemd.services.ollama.serviceConfig.LogLevelMax = "warning";

    # No firewall entry: ollama never answers the LAN and the local containers
    # come through pasta, so opening 11434 would only expose an unauthenticated
    # API. policy.nix clears this list anyway.
  };
}
