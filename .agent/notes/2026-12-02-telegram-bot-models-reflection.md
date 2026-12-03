# 2026-12-02 — Telegram bot: model switching and a real reflection pass

Repo: `github:neg-serg/telegram-notify` `d25e3b1`. Host commit: the lock bump that pins it.

## What the chat can do now

- `/model` lists the llama-swap fleet: id, aliases, loaded state, a ✅ on the active one.
- `/model <id|alias|unique prefix>` switches the answer model and persists it in
  `PILL_BOT_STATE_DIR/model` (files, not a database — the bot is a root service). `/model default`
  drops the override. An unknown name answers with the closest ids, never silently falls back.
- `/reflect` shows the policy, the critic model and the answer model; `/reflect on|off|auto` and
  `/reflect model <id|default>` change them.
- `/help` lists the new commands; `/status` stays the deterministic snapshot.

## Reflection

The first draft is no longer sent. For each question the bot picks a plan:

- `Off` — `/reflect off`, short chatter, code questions (a critic without execution feedback can
  make a correct answer worse: arXiv:2310.01798).
- `Light` — deterministic numeric check only (used_tools without host markers).
- `Full` — host markers or numbers in the draft: critic → at most one revision → numeric check.

The critic gets the question, the fresh snapshot, the tool evidence and the draft, and must answer
JSON with a **verbatim claim**, `why`, and **verbatim evidence** ("not in the snapshot" when
absent), so it cannot invent facts. The revision prompt fixes only the flagged claims and a guard
rejects a revision that is empty, under 60 % of the draft length, or under half Cyrillic. Every
number with a unit in the final text (including `32.3 / 60.5 GiB` and `127G`) must appear in the
snapshot or the tool evidence; numbers inside code fences or inline spans are skipped. Unscheduled
exchanges append one line naming the unconfirmed numbers and pointing at `/status`.

Budgets: `PILL_BOT_REFLECT_BUDGET` 60 s from the start of reflection, `PILL_BOT_REFLECT_TIMEOUT` 45
s per reflection call, critic 400 tokens at temperature 0, revision 1200. Any failure logs and falls
back to the draft; reflection errors never reach the chat.

`completion` retries once after 900 ms: llama-swap answers 500 `group: model unloaded` while it
swaps the backend, which is exactly the moment a `/model` switch hits.

## Verification

- Unit: 44 tests in the pill-bot binary (plans, alias resolution, critique parsing for both schemas,
  numeric claims and code exemption, revision guard, settings round-trip, `format_models`).
- End-to-end with a fake Bot API and a scripted model (`PILL_BOT_CURL`/`PILL_BOT_API_BASE`, no
  Telegram, harness in `/tmp/bot-e2e`): `/model` listing and switching with persistence, `/reflect`
  status and `model`, simple chatter → one model call, host question with a `fix` critique → three
  calls and the placeholder edits (checking → revising), malformed critique → draft, code question →
  one call, invented number → warning, legitimate snapshot number → no warning.
- Live through the real llama-swap with `qwen3.8-4b`: 12.5 s draft→critic→revision, Russian answer,
  the code blocks not flagged after the code exemption.
- Fleet probe (separate agent): `gpt-oss-20b` is the best critic (0.93 s, valid JSON, catches a
  wrong number); `qwen3.8-4b` is a cheap fallback; `falcon-h1r-7b` is broken here (502 with tools,
  otherwise English reasoning only); `ornith-1.5-9b` needs more than 300 tokens as a critic.

## Gaps

1. The default critic is the answer model, so no swap cost — but `gpt-oss-20b` is measurably better
   at the cost of two llama-swap swaps per reflected answer; `/reflect model gpt-oss-20b` opts in.
1. `finish_reason` is still ignored: a truncated draft is not marked.
1. The reflection prompts are validated on 4B and 27B answers by eye; there is no scored benchmark.

## Update 2026-12-03

`gpt-oss-20b` was retired from llama-swap on 2026-12-03 and its weights were deleted, so the opt-in
critic `/reflect model gpt-oss-20b` no longer resolves (the bot answers with the closest ids). The
default — the answer model — is unaffected; `qwen3.8-4b` remains the cheap fallback. The remote
`inkling-2-mini-q4` tier went the same day for the same reason: its weights never reached the 24 GB
box.
