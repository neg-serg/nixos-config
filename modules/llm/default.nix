# Local LLM stack on trantor: ollama (11434, loopback only), llama-swap (9292,
# the tiers registered in slots.nix) and llama-rerank (8013). Gated on
# `features.llm.enable` (modules/features/llm.nix, enabled for trantor).
# One model is resident at a time: 16 GB card, ~4 GB of it is the desktop.

# Ollama: `pkgs.ollama-rocm`, static `ollama` user, model store on the zero
# pool (`/zero/ai/ollama`) — never on the system disks or in the store.
# Loopback only: nothing network-reachable answers here.

# llama-swap: one OpenAI-compatible endpoint, `model` picks a backend; the
# tiers (window, TTL, aliases, command) are records in slots.nix, read by the
# router and the guard proxy alike. Every served model is uncensored: aligned
# weights refuse too much for this stack. Idle backends unload after
# `globalTTL` 60 s, and the game guard drops them at once when a game starts
# (modules/llm/llama-swap.nix).

# `llmctl unload` POSTs `/api/models/unload` per resident model and returns in
# ~0.1 s; the blanket `GET /unload` blocked until the backend was gone and hung
# for its whole timeout while a model was still starting.

# Vulkan (`pkgs.llama-cpp-vulkan`) is the fast path on gfx1201; `--cpu-moe` is
# a trap here (3-8 tok/s). `llmctl prewarm [model]` reads the gguf files into
# the page cache with `vmtouch -t`, never VRAM: 12.7 GB ahead turns the 8.3 s
# cold load of the 27B slot into 2.5 s. The pages are reclaimable,
# `llmctl prewarm --check` reports residency without reading, and the paths
# come from the live config, so they cannot drift from slots.nix.

# `qwen3.8-27b-abliterated` is the quality tier: dense 27B at ~3.5 bpw, 32k
# with q4_0 KV. `--reasoning off` is mandatory — without it the reply carries
# an empty `content`. Its `vision` twin adds the bf16 projector at 16k: VRAM
# forces the split (with the projector at 32k, 16020 of 16304 MiB were gone
# next to a 2.9 GiB desktop, 0.28 GiB of headroom; at 16k, 15660).

# The game guard matches any argv carrying a `.exe` token, so a bench command
# that names a game (`pgrep -f RCTClassic.exe`) keeps it latched: the backend
# is unloaded every 20 s and every request dies with 502. Use a bracketed
# pattern (`pgrep -f 'RCT[C]lassic'`) — or any spelling without the literal
# token — while benching or driving models.

# `llmctl commit` uses the 27B (`commit` alias); `--model auto` reuses a
# resident model only when it is a writer (the 27B quants, including the
# vision slot). Where only part of the layers keep keys, context is cheap:
# 32k -> 64k cost <200 MB with q8_0 KV, and `-ub 1024` bought +29% prefill.
# MTP speculation is rejected: slower (46 vs 65 tok/s) and wrong on quantized
# targets (llama.cpp #25618).

# Sibling pieces: voxinput (voice → text, modules/llm/pkgs.nix), pic-ocr
# (rust-pkgs/local-bin-desktop: neural OCR only, PIC_OCR_NN_MODEL overrides,
# images never leave the machine) and the user-level ollama fallback for hosts
# without the system service (modules/user/nix-maid/sys/user-services.nix).

# stable-diffusion.cpp (Vulkan; the binaries are `sd-cli`/`sd-server` in this
# nixpkgs), models in `/zero/ai/image` (SDXL base + VAE, TAESD, FLUX.1-schnell
# q4_k + clip_l/t5xxl). Verified on the RX 9070 XT.

# SDXL: `--taesd` is required — a full VAE decode wants one >4 GB Vulkan
# buffer and RADV caps an allocation at ~4 GiB (OOM); CPU decode takes 170 s
# and yields blank output. FLUX: t5xxl on CPU (fp8 4.9 GB + unet 6.4 GB
# overflows VRAM and dies silently), `--cfg-scale 1.0` against SDXL's ~6, and
# ~39 s end-to-end.

#   sd-cli -m /zero/ai/image/sd_xl_base_1.0.safetensors \
#     --vae /zero/ai/image/sdxl_vae.safetensors \
#     --taesd /zero/ai/image/taesdxl.safetensors -H 1024 -W 1024 \
#     -p "a red apple on a wooden table" --steps 20 --cfg-scale 6 \
#     --sampling-method euler --backend diffusion=vulkan0,clip=cpu -v

#   sd-cli --diffusion-model /zero/ai/image/flux1-schnell-q4_k.gguf \
#     --vae /zero/ai/image/ae.safetensors --clip_l /zero/ai/image/clip_l.safetensors \
#     --t5xxl /zero/ai/image/t5xxl_fp8_e4m3fn.safetensors \
#     -p "a cute cat sitting on a windowsill, golden hour light" \
#     --cfg-scale 1.0 --sampling-method euler --steps 4 -v \
#     --backend "diffusion=vulkan0,clip=cpu,t5xxl=cpu"

# Krea 2 Turbo (image): runs in ComfyUI via `krea2 "prompt" [--height N -W N]` or
# the UI workflow `user/default/workflows/krea2_turbo_t2i.json` in
# `/zero/ai/video/comfyui`. Weights (filled by hand): `krea2_turbo_int8_convrot.safetensors`
# (12.6 GiB) and `qwen3vl_4b_fp8_scaled.safetensors` (CLIPLoader type `krea2`, kept on CPU),
# VAE is `qwen_image_vae.safetensors`. int8_convrot is used because torch 2.9.1+rocm6.4
# lacks FP8 _scaled_mm and fp8_scaled OOMs on 16 GiB; int8 uses native HIP WMMA kernels.
# Turbo samples 8 steps, cfg 1.0, euler/simple. Upstream: https://huggingface.co/Comfy-Org/Krea-2

# Qwen-Image: the reference bf16 diffusers weights (54 GB) under
# `/zero/ai/video/models/Qwen-Image`, run by `run2.py` in two phases (embed
# caching, then the transformer streamed per block from a 39 GB on-disk
# group-offload cache). Neither `device_map="cuda"` nor sequential CPU offload
# fits: 41.9 GB of transformer against 15.9 GiB of VRAM, and encoder plus
# transformer exceed the 60 GB of RAM (verified swap thrashing).

# Run that runner from a normal shell — in a tool sandbox `/dev/kfd` is
# unreachable and torch sees zero HIP devices — with
# HSA_OVERRIDE_GFX_VERSION=12.0.0 and TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1;
# the full invocation is in that directory's README.md. 1328x1328, 50 steps:
# 20.9 s/step.

# A `no_proxy` carrying a bare `::1` breaks huggingface_hub/httpx
# (`Invalid port: ':1]'`); the runner pops it and the README's download
# command strips it with `env -u`.

# Embeddings: `qwen3-embedding` in the ollama store (4096 dims) stays for
# rag-search; llama-swap serves `Qwen3-Embedding-0.6B` as `embed` (1024 dims,
# last-token pooling).

# Reranker: `llama-rerank` (modules/llm/rerank.nix) on 8013, always on, and
# rag-search's default; deliberately not a slot — llama-swap cannot proxy
# `/v1/rerank` and Qwen3-Reranker needs chat-template scoring.

# OCR: the `ocr` slot (PaddleOCR-VL-1.6) takes prompt selectors (`OCR:`,
# `Table Recognition:`, `Formula Recognition:`, `Chart`, `Seal`) and `ocr
# FILE...` (modules/cli/ocr.nix) is the CLI over it.

# Disk layout under `/zero/ai`: `ollama` (model store), `llama` (llama.cpp
# GGUFs), `image` (stable-diffusion.cpp), `embeddings` (reranker), `asr`,
# `ocr`, `video` (ComfyUI, Qwen-Image, WanGP), plus `music`, `imgproc`, `3d`,
# `whisperx`; `glm52_i4` is an empty leftover that needs root to remove
# (`/zero/ai` is root-owned). All of it is filled by hand, not by Nix.

{
  neg,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ollama;

  # On-demand: the 548 MiB ROCm closure lives in a GC root, not in the system
  # image. The daemon runs as the `ollama` user, which cannot fetch the flake
  # (Nix refuses a git repository it does not own), so a oneshot running as the
  # main user materialises the root at a shared path and overrides ExecStart.
  # The launcher stays on PATH for the `ollama` CLI (its own root under $HOME).
  onDemand = config.lib.neg.onDemand pkgs;
  ollamaLauncher = onDemand {
    name = "ollama";
    attr = "ollama";
  };

  nixAppsRoot = "/var/lib/nix-apps";
  systemRoot = "/var/lib/nix-apps-system";
  ollamaStaging = "${nixAppsRoot}/ollama";
  ollamaRoot = "${systemRoot}/ollama";
  # Root-owned pin for the system service; see lib/nix-app-pin.nix.
  ollamaPin = (config.lib.neg.onDemandPin pkgs) {
    name = "ollama";
    pattern = "ollama";
  };
  ollamaEnsure = pkgs.writeShellScriptBin "ollama-ensure" ''
    set -eu
    root=${lib.escapeShellArg ollamaStaging}
    if [ -e "$root" ]; then
      exit 0
    fi
    mkdir -p ${nixAppsRoot}
    rm -f "$root"
    out=$(${config.nix.package}/bin/nix build --no-link --print-out-paths 'git+file:///etc/nixos#ollama')
    ${config.nix.package}/bin/nix-store --add-root "$root" --indirect --realise "$out" >/dev/null
  '';
in
{
  imports = neg.importDir {
    dir = ./.;
    includeDirs = true;
    # Data, not a module: the slot registry shared by llama-swap.nix and
    # proxy.nix (imported by name there).
    exclude = [ "slots.nix" ];
  };
  config = lib.mkIf (config.lib.neg.enabled "llm") (
    lib.mkMerge [
      {
        services.ollama = {
          package = ollamaLauncher; # CLI on PATH, built on first use
          # RX 9070 XT (Navi 48, gfx1201) — native ROCm support, no override
          user = "ollama";
          group = "ollama";
          modelsDir = "/zero/ai/ollama"; # existing 413G model store on the zero pool
        };

        systemd.services.ollama-ensure = {
          description = "Materialise the on-demand ollama root (staging GC root at /var/lib/nix-apps)";
          wantedBy = [ "multi-user.target" ];
          before = [ "ollama.service" ];
          after = [
            "network.target"
            "systemd-tmpfiles-setup.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            User = config.lib.neg.mainUser;
          };
          script = "${ollamaEnsure}/bin/ollama-ensure";
        };

        systemd.services.ollama-pin = {
          description = "Pin the on-demand ollama build as a root-owned GC root";
          wantedBy = [ "multi-user.target" ];
          wants = [ "ollama-ensure.service" ];
          after = [
            "ollama-ensure.service"
            "systemd-tmpfiles-setup.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${ollamaPin}/bin/nix-app-pin-ollama";
          };
        };

        systemd.services.ollama = {
          wants = [ "ollama-ensure.service" ];
          requires = [ "ollama-pin.service" ];
          after = [
            "ollama-ensure.service"
            "ollama-pin.service"
          ];
          serviceConfig.ExecStart = lib.mkForce "${ollamaRoot}/bin/ollama serve";
        };

        # Recursively fix ownership of the model store for the ollama user and
        # keep the main user in the ollama group to manage model files.
        systemd.tmpfiles.rules = [
          # /var/lib/nix-apps itself is owned by modules/system/nix-apps.nix.
          "d /zero/ai 0755 root root -"
          "d /zero/ai/ollama 0770 ollama ollama -"
          "Z /zero/ai/ollama 0770 ollama ollama -"
          # llama.cpp / llama-swap model store, managed by the main user
          "d /zero/ai/llama 0755 ${config.users.main.name} ${config.users.main.name} -"
        ];
        # tmpfiles refuses paths under /zero/ai: /zero is owned by neg, so the
        # neg→root transition trips systemd's unsafe-path check and the rules
        # are skipped silently. Create the dirs via activation instead.
        system.activationScripts.ai-model-dirs = lib.stringAfter [ "users" ] ''
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/image
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/embeddings
          # music AI models: rave weights, stem renders
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/music
          # image processing: rembg BiRefNet/u2net, upscalers
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/imgproc
          # 3D generation: TripoSR weights
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/3d
          # whisperx STT/diarization models
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/whisperx
          # OCR models: marker/surya
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/ocr
          # speech recognition: GigaAM and Parakeet via sherpa-onnx
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/asr
          # WanGP tree (checkout + venv + weights), managed by hand;
          # /zero/ai/video is root-owned, so only this leaf is ours.
          install -d -o ${config.users.main.name} -g ${config.users.main.name} -m 0755 /zero/ai/video/wangp
        '';
        users.users."${config.users.main.name}".extraGroups = lib.mkAfter [ "ollama" ];
        # nixpkgs sets DynamicUser=true even with a static user; force it off
        # so the service runs as the real ollama user and owns its store.
        systemd.services.ollama.serviceConfig.DynamicUser = lib.mkIf cfg.enable (lib.mkForce false);
      }
    ]
  );
}
