# Slot registry: one record per shared model tier — the name a request selects,
# its context window, the idle TTL, the aliases clients may use instead of the
# name and the command that serves it. Both consumers read this file: llama-swap
# renders `settings.models` from `cmd`/`ttl`/`aliases`, and the guard proxy
# takes `ctx` for its profiles, so a tier is described once and the two cannot
# disagree about its window. Models that exist for one module only (the
# GUI-agent slots in gui.nix and uitars.nix) still add their own rows there.
{ pkgs, lib }:
let
  # Models live on the zero ZFS pool, never in the store (multi-GB files).
  # Anything that fits the 16 GB card is served whole; the remote tiers run on
  # the 7900 XTX box and are proxied, never loaded here.
  modelDir = "/zero/ai/llama";
  llamaVulkan = lib.getExe' pkgs.llama-cpp-vulkan "llama-server";
  # Inkling-2-Mini is the only model here that needs a llama.cpp newer than
  # nixpkgs' 0.7.0: its `inkling2_loop` graph (#32694) and the looped-layer
  # scale fix (#32704, still open) live in github:neg-serg/nixos-pkgs (packages/llama-cpp-inkling), kept as
  # a second binary so the rest of the stack stays on the stable build.
  llamaInkling = lib.getExe' pkgs.llama-cpp-inkling "llama-server";
  # Qwen4-35B-A3B needs a llama.cpp newer than nixpkgs' 1.0.0: the `qwen4`
  # architecture (#33626) and the RDNA4 Flash Attention tuning (#33683) both
  # landed on master in December 2026. The pin lives in github:neg-serg/nixos-pkgs
  # (packages/llama-cpp-qwen4), a second binary so the stable build serves the rest.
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

  # The remote tiers are one ssh line to the box; the start variants add the
  # keepalive, so the difference is the `opts` argument.
  # allow-absolute-home: the path is on the remote host, which has no root
  remoteCtl = opts: name: ''
    /run/current-system/sw/bin/ssh -T -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 ${opts}user@192.168.0.144 /home/user/bin/${name}
  '';
  remoteStart = remoteCtl "-o ServerAliveInterval=15 ";
  remoteStop = remoteCtl "";

  # A local slot: the tier identity plus the llama.cpp command that serves it.
  # `ctx` is the window the backend is started with, and the same value reaches
  # the proxy guard, so no record repeats it.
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
  # Ornith-1.5-9B (MIT) — the same qwen35 family as the 27B, so the installed
  # llama.cpp already serves it. 5.4 GB of weights + 0.9 GB projector leave
  # room for a wide KV on the 16 GB card; 32k is the practical agent window.
  # Tool calls and vision ride the model's own chat template (--jinja).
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

  # Inkling-2-Mini (Apache-2.0, 26.07B MoE, vision, 1M native window) — the
  # first tier that runs on `llamaInkling` rather than the stable build (see the
  # binding above). Measured 2026-11-21 with 2.4 GiB of desktop on the card:
  # IQ3_XXS 10.87 GiB, prefill 232 t/s on a 7.5k prompt (287 at 2.9k), decode
  # 27.4 t/s, 15.8-16.1 GiB of VRAM at 16k and at the 32k the tier ships —
  # llama.cpp sizes the compute buffers from what is free, so the wider window
  # costs prefill and nothing in memory.
  #
  # The Q3_K_XL variant left the fleet on 2026-12-05: 834 MiB left for KV and
  # compute meant prefill 58.6 t/s against 232, and it needed a desktop quiet
  # enough to load with 66 MiB to spare — a browser tab could spill it.
  #
  # The price is speed, and it is the looped graph, not the card: layers 6-17
  # run three times, so the model costs ~3x the layer compute of a same-size
  # plain MoE. For scale, on the same 7.5k prompt and this box: qwen3.8-27b
  # prefills at 1051 t/s and decodes 37.9, the 9B ornith at 3671 / 88.5
  # (fleet probe, 2026-11-21). What it buys on the fleet's own tasks:
  # chem 13/13, fp 6.0/6, Lean 7/7 — the top scores in the catalog.
  #
  # The IQ3 tier is the deliberate pick — the prefill is what any prompt over a
  # few hundred tokens feels. An agent loop over a 20k prompt is ~70 s here.
  #
  # `--reasoning-effort low`: the template's own knob. At the model's
  # 0.9 default a one-line RU question spent 500 tokens thinking and returned an
  # empty `content`; at `low` the same question answers in ~450 tokens, a third
  # of them thinking.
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

  # PaddleOCR-VL-1.6 (0.47B, Apache-2.0) — document parsing: layout, tables,
  # formulas, handwritten scans. A specialized doc-VLM; a general vision model
  # loses structure. llama-server learned the paddleocr arch (#18825), and the
  # GGUF carries its chat template. One page fits 16k with room to spare.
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

  # The two document-OCR engines measured against the removed tesseract on a
  # 2026-11-08 scan (Russian prose, a table, a formula, noise + 0.4° rotation):
  # olmOCR-2 7B read 14/14 key fields at 0.00% CER in ~30 s per page; dots.ocr
  # 13/14 at 0.65% in ~13 s and emits tables as HTML. The 0.47B PaddleOCR-VL
  # above stays the 2 s path, so these two are for pages that have to be exact
  # and can wait. Both are Qwen2.5-VL-derived, 8k context is one page.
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

  # Qwen3.8-27B abliterated (IQ3_S, ~3.5 bpw) — the quality tier: dense 27B,
  # the highest bits-per-weight of anything served here. The image tier runs
  # the same weights with a projector in `qwen38vision` below. Dense
  # attention makes the KV cache expensive: q8_0 only leaves room for ~8k, so
  # both run q4_0 and the context is 32k — measured 2026-11-05 at 13.75 GiB
  # with the desktop (2.15 GiB of headroom), 1069 tok/s prefill on a 9.5k
  # prompt and 30.5 tok/s decode at that depth. The old "32k spills to ~4 tok/s"
  # note was wrong: it came from a llama-bench run taken while llama-swap still
  # held another model, so the two shared the card. Always `llmctl unload`
  # before measuring outside the router. 32k also fits the ~20k-token agent
  # prompt with room for its answer. `--reasoning off` is mandatory: without
  # it the reply arrives with an empty `content` (everything to reasoning).
  #
  # Vision (2026-11-11): the Qwen3.8 release is natively multimodal and the
  # huihui GGUF repo ships `mmproj-model-bf16.gguf` (0.87 GiB) for exactly
  # these weights; the file lives next to them as
  # `mmproj-qwen38-27b-bf16.gguf`. The text slot above stays projector-free on
  # purpose: `qwen38vision` below serves the same weights with the projector
  # and the `vision` alias, at half the context. Measured on 2026-11-11 with a
  # 963-token screenshot and a 2.9 GiB desktop: 32k peaked at 16020 of 16304
  # MiB (0.28 GiB left), 16k at 15660 (0.64 GiB left). The KV cache is small
  # here (the 27B is hybrid attention, most layers carry no per-token KV), so
  # halving the window buys only ~0.35 GiB — the image graph and the bf16
  # projector dominate. 16k still holds a dozen images, and the margin now
  # survives a browser tab.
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

  # The `vision` tier: same IQ3_S weights, plus the bf16 projector and a
  # smaller window (see the note above). Warm numbers on that screenshot:
  # 9.5 s, 753 tok/s prefill, 37.9 tok/s decode. The 8B that used to hold
  # `vision-fast` was faster (2.8 s, 93 tok/s) and transcribed the image with a
  # neutral prompt, but refused the structured "list the table rows verbatim"
  # request outright — the 27B answered it. Abliteration thins refusals, it does not
  # remove them, so the bigger model owns the alias.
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

  # Two Kubernetes specialists, both Q8_0 and new to the fleet: ~0.7 GiB of
  # weights together plus ~0.65 GiB of q8_0 KV. A 0.5B and a 0.6B beat the
  # general tiers here only at their own lane, and neither is abliterated —
  # these are the only published weights of the fine-tunes, and kubectl/YAML
  # is not where refusals live. Pick by job: `k8s-qwen2.5-0.5b` turns a
  # request into a kubectl line, `magos-k8s-0.6b` diagnoses a broken cluster
  # given the evidence.
  #
  # k8s_Qwen2.5-0.5B-Instruct (Apache-2.0) — Qwen2.5-0.5B-Instruct tuned on
  # chowmean/kubernetes_commands. In practice it is a `kubectl` command
  # generator in the trained shape ("Command: kubectl … / Description: …"):
  # straightforward verbs come out right (`kubectl scale deployment web
  # --replicas=5 -n shop`), the edges are the dataset's — "list pods not
  # Running" returns `--field-selector=status.phase!=Running -n *` instead of
  # `-A`, it bolts on `-n prod`, and a YAML-manifest request still comes back
  # as a command with an invented `--memory=`/`--max-size=` flag. The base
  # model is multilingual, so Russian prompts are answered in Russian, but
  # poorly (it defined a Deployment as "a namespace holding the state of all
  # containers"). Use it as a fast English kubectl-syntax helper — not as the
  # YAML tier and not for explanations.
  # 32k is the native Qwen2.5 window (KV ~6 KB/token at q8_0, ~0.2 GiB);
  # measured 2026-11-08: +694 MiB of VRAM with the desktop open, 183-382 tok/s
  # decode, 2.0k tok/s prefill, cold start under 2 s.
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

  # magos-k8s-0.6b (Apache-2.0) — Qwen3-0.6B with a full SFT stage (LoRA
  # merged) on ~24.5k kubehealth sessions, built as the local model behind
  # kubehealth: given collected evidence (events, describe, warnings on owned
  # objects, logs) it answers "what is wrong, the evidence, the fix, how sure"
  # in plain text, and calls four read-only tools when the cause sits in
  # another object (get_pod_logs, get_object_describe, get_object_events,
  # get_correlated_events). Thinking is ON: `--reasoning-format deepseek`
  # moves the thoughts to `reasoning_content`, and clients turn them off for
  # short notes with `chat_template_kwargs: {"enable_thinking": false}`. The
  # card asks for greedy or 0.2-0.3 sampling with repetition_penalty 1.0.
  # 8k, not the 40960 the GGUF declares: kubehealth compresses evidence to 8k
  # and the fine-tune was trained at 4096 seq len, so a longer window only
  # invites prompts outside its shape. Measured 2026-11-08: +1064 MiB of VRAM
  # (0.64 GB of weights + ~0.45 GiB of KV at 8k), 264-372 tok/s decode and
  # 10.3k tok/s prefill once the swap settles. Open-ended advice is its weak
  # spot: asked for the first checks on CrashLoopBackOff it drifts to
  # kubelet/kube-system nonsense; handed real evidence it names OOMKilled and
  # writes the fix. It needs a harness that feeds it the evidence and the tool
  # definitions — standalone, a 0.6B loses the thread.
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

  # Falcon-H1-3B-Instruct (TII, 3B, Falcon LLM license) — the small fast
  # general tier. Falcon-H1's hybrid is *parallel*, not alternating: every one
  # of the 32 blocks carries an attention branch (2 KV heads x 128 dims) next
  # to its Mamba-2 branch, so the KV cache is charged on all layers
  # (~16 KB/token at q8_0, i.e. ~1 GiB at 64k), on top of a fixed SSM state per
  # sequence. Q8_0 (3.35 GB) is nearly lossless and the whole model fits with
  # room to spare, so there is nothing to gain from a lower quant. 64k of the
  # 128k the GGUF declares: what limits a 3B here is quality, not the window.
  # The GGUF carries the ChatML template, hence `--jinja`.
  #
  # Measured 2026-11-10 on the 9070 XT: +4.3 GiB of VRAM next to the desktop,
  # the fim (removed 2026-11-17) and the reranker (8397 MiB against 4025 MiB after
  # `/unload`) — 3.1 GiB of weights, ~1.07 GiB of q8_0 KV at 64k, the rest is
  # the compute buffer. 112 tok/s decode and 405 tok/s prefill on a cold short
  # prompt, ~2.5 s from request to first token. Quality is a 3B's: chem bench
  # 8/13 (the whole phosphorus problem 0/5), and it
  # slipped 17x23 -> 431 at temperature 0. Use it
  # as the fast chat/rewrite tier, not as a reasoner.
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

  # Falcon-H1R-7B (TII, Oct 2025) — the local reasoner: Falcon-H1-7B-Base
  # cold-started on long reasoning traces and RL'd with GRPO, so it writes a
  # thought trace and then the answer. Same parallel hybrid as the 3B one size
  # up: 44 blocks, 2 KV heads x 128 dims, so the KV is ~22 KB/token at q8_0
  # (64k is ~1.4 GiB) and the GGUF declares 262k context (64k served: a 7B's
  # thoughts are long, not its working set). Q6_K (5.8 GiB) rather than Q8_0
  # (7.5 GiB): with the desk, fim and reranker on the card the difference is
  # 6 GiB of headroom against 4. The template carries `<think>`/`</think>`,
  # hence `--jinja`, and `--reasoning-format deepseek` moves the trace to
  # `reasoning_content` (without it the trace stays in `content`). Bench
  # numbers from the card are the vendor's; ours go in the catalog.
  #
  # Measured 2026-11-10 on the 9070 XT: +7.5 GiB of VRAM (11099 MiB resident
  # against 3634 MiB idle, next to the desktop, fim and reranker), 65 tok/s
  # decode, 471 tok/s prefill. Wall-clock is long because the traces are: a
  # carbonate olympiad problem is 2217 thought tokens, 49 s. The fleet's chem
  # bench is 8/13 — the same as the 3B — and the
  # phosphorus case never converges: it hit the 6000-token cap in 92 s, and a
  # 16000-token retry ran 4m18s and ended empty, still in `reasoning_content`.
  # Lean is 0/7 measured, kept as "-" in the catalog because the harness pins
  # thinking off for that bench and this template has no such switch: the
  # 2000-token cap goes to thoughts, so no code arrives. So this is the local
  # tier that shows its work on easy-to-mid problems; hard ones belong to the
  # 27B quality tier or to Inkling.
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

  # Qwen4-35B-A3B (Apache-2.0, 2026-12-04) — the first open Qwen4: 35B MoE with
  # 3B active, plus a 20B n-gram table and a 2B MTP head, 1M native window,
  # vision. The UD-Q4_K_XL file is 33.7 GiB, twice the card, so it is served from
  # three places at once: ~15 GiB of layers on the Vulkan card, the routed experts
  # of the last 29 layers in RAM (`--n-cpu-moe 29`), and the n-gram table
  # (10.99 GiB, `per_layer_token_embd`) read from /zero on demand instead of
  # being uploaded.
  #
  # Measured here 2026-12-05 with 3.8 GiB of desktop on the card and thinking off:
  # 128k ctx + the projector = 15.7 GiB VRAM, decode 45-53 t/s with MTP and 39
  # without, prefill 475 t/s on a 3.6k prompt. MTP is the Qwen4 head shipped
  # inside the quant (`--spec-type draft-mtp`), acceptance 0.68 at depth 2; at
  # depth 1 it measured the same 53 t/s, so depth 2 stays.
  #
  # `--moe-cache-mib` is a loss on this box, not the win the publisher reports:
  # a 2 GiB expert cache dropped decode from 40 to 13 t/s (the misses upload over
  # PCIe every token), so the experts are computed in place. n-cpu-moe 28 buys
  # 110 MiB of VRAM for the same speed; 29 is the default so that a browser tab
  # cannot push the model into a spill.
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
