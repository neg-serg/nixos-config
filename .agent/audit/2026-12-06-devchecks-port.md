# The scripts/dev gates became a Python package — 2026-12-06

## Problem

`just lint` drove eleven `check-*.sh` gates plus `lint-guards.sh`. Each gate re-implemented the same
contract by hand — `[repo-root]`, `set -euo pipefail`, `. lib.sh`, `REPO_ROOT="$(repo_root "$@")"`,
exit 0/1 — and each reported through its own grep/awk pipeline. The shared library carried a 90-line
`pmap` concurrency helper, and `check-all-syntax.sh` already shelled out to an inline Python heredoc
for its TOML and CSS sections. None of it could be tested below the "run the whole gate against the
tree" level; `check-doc-links.sh` had once reported "OK (0 relative links)" for months because an
`IFS` bug made it skip every link.

## Decision

One stdlib-only package, `scripts/dev/devchecks/`, entered as
`python3 -m devchecks <gate> [--root PATH]`, with eleven gates and a pytest suite. `lint.sh` keeps
only the orchestration it is good at: concurrency, report order, colour, `--changed`, and the
missing-tool skip policy. `lib.sh` keeps only the assertion harness the two regression self-tests
use. The three flake-check-only gates (`shell-palette`, `nix-wrapper`, `nix-maid-app-dirs`) keep
their check names and are called by the same CLI.

## Numbers (lines)

| Piece                                                | Before          | After                               |
| ---------------------------------------------------- | --------------- | ----------------------------------- |
| `scripts/dev` total                                  | 24 files / 4152 | 45 files / 6856                     |
| gate logic (11 `check-*` + `lint-guards` + `lib.sh`) | 1380            | 2173 (`devchecks`) + 55 (`lib.sh`)  |
| tests for those gates                                | 0               | 1762 (158 cases)                    |
| `lint.sh` (driver)                                   | 304             | 348                                 |
| `nixos-eval-gate.sh` (one file)                      | 967             | 378 entry + 635 in `eval-gate/*.sh` |

The total went **up**: Python is more explicit than grep, and the test suite did not exist before.
The win is not a line count — it is one entry point, one place per rule, deterministic output,
sorted findings, real link/regex semantics instead of `awk` re-implementations, and 158 executable
assertions where there were none. What went down is plumbing: `pmap` (90 lines) and the eleven
copies of the CLI preamble.

## What was verified, by execution

- `pytest scripts/dev/tests` — 158 passed. Every test builds a throwaway checkout and asserts the
  diagnostic a gate prints for a known-bad tree; none reads this repository.
- `just lint` — 12 of 12 gates pass, including the new `devchecks` gate.
- `just check` — every flake output evaluates and every check builds, including the new
  `devchecks-tests` (the suite runs hermetically in the sandbox) and the three rewired script checks
  (`shell-palette`, `nix-wrapper-guard`, `nix-maid-app-dirs-guard`).
- Differential against each bash original, same tree, same fixture: exit status equal and the same
  `file:line` findings on the real tree and on a synthetic break of every rule. `all-syntax` and
  `shell-palette` were additionally byte-identical, including on a tree with a syntax error per
  language and a dircolors file rejected by both real parsers.

## Behaviour that differs on purpose

- Findings are sorted by path and line instead of grep's walk order; the sets are identical.
- Gates flush stdout per line, so the merged `2>&1` report (the lint driver's log) keeps the same
  order as the shell gates.
- `shell-palette` reports a missing source file as a failure with exit 1; the bash version died in
  `awk` with exit 2.
- `nix-wrapper` reports a missing shim as a gate failure (exit 1, path named); the bash version
  aborted on the missing argv with exit 2. The flake check now copies the shim into a scratch
  checkout instead of passing its path.
- A missing `python3` skips a gate with a notice, like `taplo`/`selene`; a missing `pytest` skips
  the suite in `just lint` with the same notice. `just check` is the run that cannot skip it.

## The eval-gate split

`nixos-eval-gate.sh` was one 967-line file whose cache-key logic sat below the argument parser. It
is now a 378-line entry (usage, argument validation, tier/selector decisions, dispatch, cache store)
over five modules in `scripts/dev/eval-gate/` (`common`, `inputs`, `tree`, `cache`, `eval`).
Move-only: every moved function body is byte-identical, `--help` is byte-identical, and the 26-case
self-test passes. The tier-A key is identical at the same tree state; the tier-B key necessarily
moves because the entry file's own bytes are part of the whole-tree key — the only delta in the
proof record is the entry's own status record.

## Open

- A plain-PATH `just lint` skips the suite (`pytest` is not installed there). Either add `pytest` to
  the host profile or run the suite through `nix develop .#lint`; `just check` covers it today.
