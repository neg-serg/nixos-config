# Slot registry: one record per shared model tier — the name a request selects,
# its context window, the idle TTL, the aliases clients may use and the command
# that serves it. llama-swap renders `settings.models` from `cmd`/`ttl`/`aliases`
# and the guard proxy takes `ctx` from here, so a tier is described once and the
# two cannot disagree. Module-specific slots (gui.nix, uitars.nix) add their own.
{ pkgs, lib }:
let
  # Models live on the zero ZFS pool, never in the store (multi-GB files).
  # Anything that fits the 16 GB card is served whole; remote tiers are proxied.
  modelDir = "/zero/ai/llama";
  llamaVulkan = lib.getExe' pkgs.llama-cpp-vulkan "llama-server";
  # Inkling-2-Mini needs a llama.cpp newer than nixpkgs' 0.7.0: its
  # `inkling2_loop` graph (#32694) and the looped-layer scale fix (#32704, still
  # open) live in github:neg-serg/nixos-pkgs (packages/llama-cpp-inkling).
  llamaInkling = lib.getExe' pkgs.llama-cpp-inkling "llama-server";
  # Qwen4-35B-A3B needs newer than nixpkgs' 1.0.0: the `qwen4` architecture
  # (#33626) and the RDNA4 Flash Attention tuning (#33683) landed on master in
  # December 2026 — github:neg-serg/nixos-pkgs (packages/llama-cpp-qwen4).
  llamaQwen4 = lib.getExe' pkgs.llama-cpp-qwen4 "llama-server";

  # Static argv for a local llama.cpp backend. Model-specific switches stay in
  # extraArgs; PORT is expanded by llama-swap's shell when it starts the model.
  mkLocalCommand =
    {
      binary ? llamaVulkan,
      model,
      mmproj ? null,
      context,
      extraArgs ? "",
    }:
    lib.concatStringsSep " " (
      [
        binary
        "--device"
        "Vulkan0"
        "-m"
        "${modelDir}/${model}"
      ]
      ++ lib.optionals (mmproj != null) [
        "--mmproj"
        "${modelDir}/${mmproj}"
      ]
      ++ [
        "--host"
        "127.0.0.1"
        "--port"
        "\${PORT}"
        "-c"
        (toString context)
        "-np"
        "1"
      ]
      ++ lib.optional (extraArgs != "") extraArgs
    );

  # One ssh line to the remote box; the start variant adds the keepalive.
  # allow-absolute-home: the path is on the remote host, which has no root
  remoteCtl = opts: name: ''
    /run/current-system/sw/bin/ssh -T -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 ${opts}user@192.168.0.144 /home/user/bin/${name}
  '';
  remoteStart = remoteCtl "-o ServerAliveInterval=15 ";
  remoteStop = remoteCtl "";

  # `ctx` is the window the backend starts with, and the same value reaches the
  # proxy guard, so no record repeats it.
  mkLocalSlot =
    {
      ctx,
      ttl ? null,
      aliases,
      ...
    }@args:
    {
      inherit ctx ttl aliases;
      cmd = mkLocalCommand (
        (builtins.removeAttrs args [
          "ctx"
          "ttl"
          "aliases"
        ])
        // {
          context = ctx;
        }
      );
    };
in
{
  # Ornith-1.5-9B (MIT) — same qwen35 family as the 27B, so the stable
  # llama.cpp serves it. 5.4 GB of weights + 0.9 GB projector leave room for
  # 32k of KV on the 16 GB card; tool calls and vision ride `--jinja`.
  "ornith-1.5-9b" = mkLocalSlot {
    ttl = 300;
    aliases = [
      "ornith9b"
      "ornith-small"
      "vision-fast"
    ];
    model = "ornith-9b/Ornith-1.5-9B-Q4_K_M.gguf";
    mmproj = "ornith-9b/mmproj-Ornith-1.5-9B-BF16.gguf";
    ctx = 32768;
    extraArgs = "--flash-attn on --jinja";
  };

  # Inkling-2-Mini (Apache-2.0, 26.07B MoE, vision) runs on `llamaInkling` (see
  # above). IQ3_XXS is 10.87 GiB and fills the card at 16k and at the 32k served
  # here: llama.cpp sizes compute buffers from free VRAM, so a wider window costs
  # prefill (232 t/s), not memory; decode 27.4 t/s. Layers 6-17 run three times,
  # the speed price. `--reasoning-effort low` is required — at the 0.9 default a
  # one-line question spent 500 tokens thinking and returned empty `content`.
  "inkling-2-mini" = mkLocalSlot {
    ttl = 900;
    aliases = [
      "inkling"
      "inkling-mini"
    ];
    binary = llamaInkling;
    model = "inkling-2-mini/Inkling-2-Mini-UD-IQ3_XXS.gguf";
    mmproj = "inkling-2-mini/mmproj-F16.gguf";
    ctx = 32768;
    extraArgs = "--flash-attn on --fit off --jinja --reasoning-effort low";
  };

  # PaddleOCR-VL-1.6 (0.47B, Apache-2.0) parses documents — layout, tables,
  # formulas, scans; a general vision model loses structure. llama.cpp learned
  # the arch (#18825); the GGUF carries the template, one page fits 16k.
  "ocr" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "paddleocr"
      "document"
    ];
    model = "ocr/PaddleOCR-VL-1.6-GGUF.gguf";
    mmproj = "ocr/PaddleOCR-VL-1.6-GGUF-mmproj.gguf";
    ctx = 16384;
    extraArgs = "--flash-attn on --jinja";
  };

  # High-quality OCR for pages that must be exact and can wait: on a 2026-11-08
  # Russian scan olmOCR-2 7B read 14/14 key fields at 0.00% CER (~30 s/page)
  # and dots.ocr 13/14 at 0.65% (~13 s, tables as HTML); PaddleOCR-VL stays the
  # 2 s path. Both are Qwen2.5-VL-derived, 8k context is one page.
  "ocr-olm" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "olmocr"
      "doc-hq"
    ];
    model = "ocr-test/allenai_olmOCR-2-7B-1025-Q6_K.gguf";
    mmproj = "ocr-test/mmproj-allenai_olmOCR-2-7B-1025-f16.gguf";
    ctx = 8192;
    extraArgs = "--flash-attn on --jinja";
  };

  "ocr-dots" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "dotsocr"
      "doc-fast"
    ];
    model = "ocr-test/dots.ocr-Q8_0.gguf";
    mmproj = "ocr-test/mmproj-dots.ocr-Q8_0.gguf";
    ctx = 8192;
    extraArgs = "--flash-attn on --jinja";
  };

  # Qwen3-Embedding-0.6B (Apache-2.0) — retrieval embeddings. Qwen3 uses
  # last-token pooling, which the GGUF metadata does not set by itself.
  "embed" = mkLocalSlot {
    ttl = 600;
    aliases = [ "embeddings" ];
    model = "embed/Qwen3-Embedding-0.6B-Q8_0.gguf";
    ctx = 8192;
    extraArgs = "--embeddings --pooling last";
  };

  # Qwen3.8-27B abliterated (IQ3_S, ~3.5 bpw): the quality tier, dense and the
  # highest bits-per-weight served. Dense attention makes KV expensive, so both
  # caches run q4_0 and the window is 32k — 13.75 GiB with the desktop, 1069
  # tok/s prefill on a 9.5k prompt, 30.5 tok/s decode. `--reasoning off` is
  # mandatory: otherwise the reply has an empty `content`. Unload before
  # measuring outside the router: "32k spills" was two models on one card.
  "qwen3.8-27b-abliterated" = mkLocalSlot {
    ttl = null;
    aliases = [
      "qwen3.8"
      "ru"
      "commit"
    ];
    model = "abliterated/Qwen3.8-27B-abliterated-IQ3_S.gguf";
    ctx = 32768;
    extraArgs = "--flash-attn on --fit off --reasoning off --cache-type-k q4_0 --cache-type-v q4_0 --jinja";
  };

  # Same weights plus the huihui bf16 projector (`mmproj-qwen38-27b-bf16.gguf`,
  # 0.87 GiB) at 16k; the text slot stays projector-free. VRAM forces the split:
  # with the projector at 32k the backend peaked at 16020 of 16304 MiB next to a
  # 2.9 GiB desktop (0.28 GiB left), 16k 15660 (0.64 GiB) — the image graph and
  # projector cost the window, not the KV. Warm on a 963-token screenshot: 9.5 s,
  # 753 tok/s prefill, 37.9 tok/s decode. The faster 8B refused structured tables.
  "qwen3.8-27b-vision" = mkLocalSlot {
    ttl = 30;
    aliases = [
      "vision"
      "vision-27b"
    ];
    model = "abliterated/Qwen3.8-27B-abliterated-IQ3_S.gguf";
    mmproj = "abliterated/mmproj-qwen38-27b-bf16.gguf";
    ctx = 16384;
    extraArgs = "--flash-attn on --fit off --reasoning off --cache-type-k q4_0 --cache-type-v q4_0 --jinja";
  };

  # Two Kubernetes specialists, both Q8_0: neither is abliterated (these are the
  # only published weights of the fine-tunes, and kubectl/YAML is not where
  # refusals live). `k8s-qwen2.5-0.5b` turns a request into a kubectl line,
  # `magos-k8s-0.6b` diagnoses a broken cluster given the evidence.

  # k8s_Qwen2.5-0.5B-Instruct (Apache-2.0), tuned on chowmean/kubernetes_commands:
  # a kubectl generator in the trained shape ("Command: … / Description: …").
  # Plain verbs come out right; the edges are the dataset's — no `-A`, a stray
  # `-n prod`, invented `--memory=` flags, YAML asked for comes back as a command.
  # Its Russian is poor. Not the YAML tier and not for explanations. 32k native
  # window (KV ~6 KB/token at q8_0), +694 MiB of VRAM, 183-382 tok/s decode.
  "k8s-qwen2.5-0.5b" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "k8s"
      "kubectl"
    ];
    model = "k8s/k8s-Qwen2.5-0.5B-Instruct.Q8_0.gguf";
    ctx = 32768;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0";
  };

  # magos-k8s-0.6b (Apache-2.0) — Qwen3-0.6B with a full SFT stage (LoRA merged)
  # on ~24.5k kubehealth sessions: given evidence it says what is wrong, the fix
  # and how sure, and calls four read-only tools when the cause is elsewhere.
  # Thinking is ON (`--reasoning-format deepseek` moves thoughts to
  # `reasoning_content`). 8k, not the declared 40960: kubehealth compresses to 8k
  # and the fine-tune trained at 4096. Needs a harness feeding it the evidence.
  "magos-k8s-0.6b" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "magos"
      "k8s-diag"
    ];
    model = "k8s/magos-k8s-0.6b-q8_0.gguf";
    ctx = 8192;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0 --reasoning-format deepseek";
  };

  # Falcon-H1-3B-Instruct (TII, 3B) — the small fast general tier. Its hybrid is
  # *parallel*: every one of the 32 blocks carries an attention branch next to its
  # Mamba-2 branch, so KV is charged on all layers (~16 KB/token at q8_0, ~1 GiB
  # at 64k) plus a fixed SSM state. Q8_0 (3.35 GB) is nearly lossless, 64k of the
  # declared 128k because quality limits a 3B. Measured +4.3 GiB of VRAM,
  # 112 tok/s decode, 405 tok/s prefill, ~2.5 s to first token; chem 8/13.
  "falcon-h1-3b" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "falcon-3b"
      "falcon3b"
      "falcon"
    ];
    model = "falcon/Falcon-H1-3B-Instruct-Q8_0.gguf";
    ctx = 65536;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0";
  };

  # Falcon-H1R-7B (TII) — the local reasoner: Falcon-H1-7B-Base cold-started on
  # long traces and RL'd with GRPO, so it writes a thought trace then the answer.
  # Same parallel hybrid one size up (44 blocks, ~22 KB/token at q8_0, 64k ≈ 1.4
  # GiB; 262k declared, 64k served). Q6_K over Q8_0 for headroom;
  # `--reasoning-format deepseek` moves the trace out of `content`. Measured
  # +7.5 GiB, 65 tok/s decode, 471 tok/s prefill; good on easy-to-mid problems.
  "falcon-h1r-7b" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "falcon-h1r"
      "h1r"
      "reasoner"
    ];
    model = "falcon/Falcon-H1R-7B-Q6_K.gguf";
    ctx = 65536;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0 --reasoning-format deepseek";
  };

  # Qwen4-35B-A3B (Apache-2.0) — 35B MoE with 3B active, a 20B n-gram table, a 2B
  # MTP head, 1M native window, vision. UD-Q4_K_XL is 33.7 GiB, twice the card, so
  # it is served from three places: ~15 GiB of layers on Vulkan, the experts of the
  # last 29 layers in RAM (`--n-cpu-moe 29`), and the n-gram table (10.99 GiB)
  # read from /zero on demand. Measured 15.7 GiB of VRAM at 128k, 45-53 t/s decode
  # with MTP. `--moe-cache-mib` is a loss (40 -> 13 t/s): experts are computed here.
  "qwen4-35b-a3b" = mkLocalSlot {
    ttl = 900;
    aliases = [
      "qwen4"
      "q4-35b"
    ];
    binary = llamaQwen4;
    model = "qwen4/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf";
    mmproj = "qwen4/mmproj-Qwen4-35B-A3B-BF16.gguf";
    ctx = 131072;
    extraArgs = "--n-cpu-moe 29 --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0 --spec-type draft-mtp --spec-draft-n-max 2";
  };

  # Qwen4-35B-A3B Heretic (synthetic0x) — abliterated Qwen4, Q4_K_M (PLE=Q5_0).
  # MTP is a separate GGUF (`-md`) unlike stock's embedded head; at
  # `--n-cpu-moe 33` the whole card sits at ~13.7 GiB VRAM (+0.3 GiB GTT),
  # decoding ~37-39 t/s with ~60% draft acceptance (prefill ~520 t/s at 10k).
  "qwen4-heretic" = mkLocalSlot {
    ttl = 900;
    aliases = [
      "q4-heretic"
      "heretic"
    ];
    binary = llamaQwen4;
    model = "qwen4-heretic/Qwen4-35B-A3B-Heretic-Q4_K_M.gguf";
    mmproj = "qwen4-heretic/mmproj-Qwen4-35B-A3B-Heretic-BF16.gguf";
    ctx = 131072;
    extraArgs = "--n-cpu-moe 33 --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0 --spec-type draft-mtp --spec-draft-n-max 2 -md ${modelDir}/qwen4-heretic/mtp-Qwen4-35B-A3B-Heretic-Q4_K_M.gguf";
  };

  # MiniCPM5-15B-A2.5B (OpenBMB, 160 experts, 2.5B active) — the fast general
  # tier. Needs `llamaQwen4`: nixpkgs' llama.cpp has no `minicpm5_moe`. Q4_K_M at
  # 128k with q8_0 KV is 15.07 GiB next to a 3.9 GiB desktop, no GTT spill; f16 KV
  # stops at 64k (15.01) because 128k f16 spills 1.1 GiB. 205 t/s decode short, 90
  # at 30k depth, and a needle at 30.6k is found. Q5_K_M fits only at 32k (0.5
  # GiB left) and the DSpark draft is a wash. Chem 8/13 (12/13 at a 16k budget —
  # the cap, not the model), Lean 2/7 -> 4/7 with the compiler loop and 0/7 with
  # thinking, fp 3.1/6.
  "minicpm5-15b-a2.5b" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "minicpm5"
      "mini5"
    ];
    binary = llamaQwen4;
    model = "minicpm5/MiniCPM5-15B-A2.5B-Q4_K_M.gguf";
    ctx = 131072;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0";
  };

  # MiniCPM5-15B-A2.5B Uncensored (AtomicChat): the same MoE with refusals
  # removed, served at the best quality that fits whole — Q6_K with 64k of q8_0
  # KV is 15.06 GiB next to a 2.4 GiB desktop, where Q6 at 128k spills 0.4 GiB
  # and prefill falls 1475 -> 410. AD-Q5_K_M keeps 128k at 14.62 GiB (KLD 0.029)
  # if the window matters more than Q6_K's 0.0218. The quality loss is the
  # abliteration, not the quant: chem 6/13, fp 2.6/6, Lean 0/7 with retries on
  # every quant of this family, against 8/13, 3.1/6 and 4/7 for the base.
  "minicpm5-15b-a2.5b-uncensored" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "minicpm5-unc"
      "mini5-unc"
    ];
    binary = llamaQwen4;
    model = "minicpm5/MiniCPM5-15B-A2.5B-Uncensored-Q6_K.gguf";
    ctx = 65536;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0";
  };

  # The same uncensored weights at Q5_K_M so a 128k window is available for
  # long conversations: 14.62 GiB with q8_0 KV, prefill 746 t/s where Q6_K
  # reaches 1475 but stops at 64k. It plans worse than the lower quants —
  # fp 1.5/6 against 2.6 (Q6_K) and 2.2 (AD-Q4) — and P6 spent 784 s in the
  # thought loop, so this is the window option, not the quality one.
  "minicpm5-15b-a2.5b-uncensored-128k" = mkLocalSlot {
    ttl = 600;
    aliases = [
      "minicpm5-unc-128"
      "mini5-unc-128"
    ];
    binary = llamaQwen4;
    model = "minicpm5/MiniCPM5-15B-A2.5B-Uncensored-AD-Q5_K_M.gguf";
    ctx = 131072;
    extraArgs = "--flash-attn on --fit off --jinja --cache-type-k q8_0 --cache-type-v q8_0";
  };

  "ornith-1.5-35b-a3b" = {
    ttl = 900;
    aliases = [
      "ornith"
      "ornith35b"
    ];
    port = 8090;
    cmd = remoteStart "ornith-start";
    cmdStop = remoteStop "ornith-stop";
  };

  "qwen3.8-27b-mxfp4" = {
    ttl = 900;
    aliases = [
      "qwen27-mxfp4"
      "qwen3.8-mxfp4"
    ];
    port = 8096;
    cmd = remoteStart "qwen27-start";
    cmdStop = remoteStop "qwen27-stop";
  };
}
