# 2026-12-02 — Telegram bot: model switching and a real reflection pass

Scope: `github:neg-serg/telegram-notify`, `src/ask.rs` and the unit in
`hosts/trantor/services/telegram-units.nix`. The bot today answers once per message with a fixed
model from `PILL_BOT_LLM_MODEL` (`qwen3.8-27b-abliterated`), up to three tool rounds, and sends the
first draft to the chat: no critique, no retry, no way to pick another model from the chat.

## Constraints

- No crates: stdlib only, the repo's own `src/lib.rs` JSON, and `curl` for HTTP.
- One answer at a time (`ANSWERING`), the model can block for minutes on a cold load.
- The bot is a root system service; it cannot use the user's `llmctl` (a desktop tool). Anything it
  needs must be HTTP on loopback or a file.
- Telegram: 4096 chars per message, edits are cheap, the placeholder is already edited in place.
- The fleet is llama-swap on `127.0.0.1:9292`: 26 models with aliases, TTL unload, cold load 20 s
  (4B) to minutes (27B).

## Part 1 — model switching (from the chat)

1. `GET /v1/models` with `curl`: ids, aliases, loaded/unloaded status.
1. New commands in `intent()`:
   - `/model` — list: current model first, then ids with aliases, `loaded`/`unloaded` marker, and a
     hint that a switch loads on the next question. Reject nothing here.
   - `/model <id|alias|unique prefix>` — resolve (exact id > alias > case-insensitive unique
     prefix), persist to `$PILL_BOT_STATE_DIR/model`, answer with old → new, next question loads it.
   - `/model default` — drop the override.
   - `/reflect [on|off|auto|model [<id|alias>]] [status]` — reflection policy and critic model.
1. Persistence: two small files (`model`, `reflect`, `critic`) in the state dir, read at startup and
   on every message; a restart keeps the chat's choice.
1. `/help` and `/status` show the active model, reflection mode and critic model.
1. Unknown model: answer with the closest ids (prefix/substring), never silently fall back.

## Part 2 — reflection (the real fix)

Pipeline for a question, after the deterministic paths:

1. **Draft** — the current tool loop (unchanged), with the question, the fresh snapshot and the tool
   results.
1. **Triage (rules, no model call)** decides whether reflection runs:
   - complexity: length, question words (почему/как/сравни/объясни/план/ошибка/не работает/что
     лучше), a draft over ~350 chars, or any tool call → reflect;
   - `/reflect off` never, `/reflect on` always, `auto` (default) = the rules above;
   - questions answered only from the snapshot still get the critic, because numbers are the thing a
     model gets wrong quietly.
1. **Critic** — one completion with the *critic model* (default: the answer model; selectable, and a
   different model is a cold swap, so the default stays the same one). The prompt is short and
   Russian, and asks for JSON only: `{"verdict":"ok"|"fix","problems":[{"what":"…","fix":"…"}]}`,
   with the hard rules: only defects that change the truth or the usefulness; no style notes; no new
   facts; unsupported claims and wrong/stale numbers are defects; a wrong answer to a question the
   tools could answer is a defect. The critic sees the question, the *fresh* snapshot, a digest of
   the tool calls and outputs, and the draft.
1. **Parse** — tolerant: fenced JSON, JSON embedded in prose, or a malformed reply. Malformed or
   empty critique means "send the draft" (never block an answer on the critic).
1. **Revise** — only when `verdict == fix` and there is at least one problem: one completion with
   the answer model, messages = system + question + the draft + a critique message that says the
   final answer must fix every listed problem, must not invent facts, and must keep the Russian
   answer shape. The result replaces the draft.
1. **Budget** — one revise round, critic `max_tokens` 400, revise 1200, and a wall-clock budget
   (`PILL_BOT_REFLECT_BUDGET`, default 180 s): if the draft already took longer than 60 % of the
   model timeout, the critic is skipped and the draft is sent with a one-line note in the log.
1. **Progress and failure** — the placeholder is edited between stages ("✍️ черновик…", "🔎
   проверяю…", "🛠 правлю…"), so a slow model does not look dead; a critic or revise failure logs and
   falls back to the draft, never to an error message.

## Part 3 — testing

Deterministic harness, no crates, no Telegram: the bot reads `PILL_BOT_CURL`, so a fake `curl`
script can serve the Bot API (`getUpdates`, `sendMessage`, `editMessageText`) and either answer the
model URL with canned JSON or forward it to the real llama-swap. `PILL_BOT_ONCE=1` runs one batch.

Cases: `/model` list and set (stub `/v1/models`), unknown model, persistence across two runs, simple
question skips the critic (one model call), complex question with `fix` critique → revised answer,
malformed critique → draft sent, critic timeout → draft sent, `/reflect off` skips.

Live: one `PILL_BOT_ONCE=1` run against the real endpoint with a small model and the fake Bot API,
to prove latency and that the pipeline works against llama-swap; then deploy to the host through
`just bump-own`-style re-lock and `just agent-switch`.

## Delegation

- Subagent A (live): probes the fleet with the bot's request shape, measures latency/tokens, finds
  failure modes, recommends answer/critic models.
- Subagent B (mechanics): llama-swap API surface, alias resolution, `llmctl`, where the model name
  is read, how the state dir is used, whether llm-proxy belongs in front.
- Subagent C (design): reflection patterns, prompts, test strategy.
- Me: part 1 code, part 2 code, the harness, deployment, and the final verification.
