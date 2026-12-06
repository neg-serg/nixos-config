# 2026-12-06 — the flake checks cut from 34 to 22, and the lint suite from 16 gates to 14

Status: done. The gate set is now "one owner per property"; the rule that produced it is at the
bottom so the count does not creep back up the same way.

## What the numbers were, before

- 34 flake checks (1205 lines in `flake/checks/`), 418 lines of `lib/*-tests.nix`, ~1100 lines of
  check scripts under `scripts/dev/`.
- 16 lint gates. `just lint` is hook-driven (`pre-commit` runs `lint --changed`), and there is no CI
  in this repository, so the flake checks only ran when a human typed `just check`.
- The checks were cheap to run (eval ~2.5 s, store hits afterwards) and expensive to keep: a second
  specification of behavior in greps, rule counts and version strings, rewritten by every legitimate
  change.

## Deleted (11 checks, and their support code)

| check                                                                                             | why it earned nothing                                                                                                              |
| ------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `absolute-home-guard`, `relative-paths-guard`, `hyprland-vars-guard`, `package-annotations-guard` | the same scripts run in `just lint` on every commit; the flake copy added a negative-control fixture and no new coverage           |
| `packages-eval`                                                                                   | `nix flake check` already instantiates every `packages.<system>.*` (visible as "(build skipped)")                                  |
| `fzf-opts-guard` (+ `lib/fzf-opts-tests.nix`)                                                     | a unit test of the predicate while `fzf-opts` parses the real values with the real fzf — the failure the predicate describes       |
| `lib-self-test` (+ `scripts/dev/lib.test.sh`)                                                     | a broken `lib.sh` fails the next lint gate loudly; the venv helpers the test really covered moved to `music-stack` with their test |
| `rollout-safety-guidance`                                                                         | greps two docs for a forbidden and a required phrase — a review rule wearing a check                                               |
| `agent-switch-recipe` (+ `scripts/dev/check-agent-switch-recipe.sh`)                              | 180 lines testing the recipe of a mechanism that is switched off (`features.security.agentSwitch`, `features.system.rolloutWatch`) |
| `audio-cpp-read-only`                                                                             | moved to `music-stack` with the script it tests                                                                                    |

`security-regressions-rollout` was not deleted: its 150-line fixture (fake repository, stubbed
`nix`/`systemctl`/`readlink`, the real watcher) only ran with the feature enabled, so the harness
went and the file kept the two root-side invariants plus the "mechanism is absent" assertion it
already had for the disabled case. `git log -- flake/checks/security-regressions-rollout.nix` holds
the harness; restore it with the feature.

## Moved to the owning repository (2 checks)

`dsh-statusline-guard` and `dsh-worktree-guard` tested binaries that `rust-pkgs` builds. They are
now `local-bin-system/check.nix` and `local-bin-tools/check.nix` there, with the assertion harness
in `lib/check-lib.sh` (staged next to the script as `lib.sh` by each `check.nix`). This is the same
split `switch-patch-guard` already uses: the input runs its own check, the host runs its own.

## Simplified

`security-regressions` dropped its rule counts (`= 9` proxy/VM rules, `= 6` LocalSend rules). Every
added port rewrote a constant while the property — a rule for 10810/2222/5900 without `-i net1`
fails, LocalSend stays reachable on any LAN — stayed the same and is still asserted.

## Lint suite: 16 → 14 gates

- `shell_palette` left the suite: the flake check `shell-palette` is the stronger version (it runs
  the file through both `dircolors` implementations, which is the bug that bit).
- `repo_stats` is gone, and so is the `stats-check` recipe: it only compared the README "By The
  Numbers" table with the tree, so every moved file demanded a README edit and it never caught
  anything else. `just stats` still prints the numbers; they are decorative, and the table was
  updated one last time (Nix Files 491).

## Follow-up, same day: the warning wall and the last duplicate

- **Every check was a nine-argument function that used two of them.** The files were split out of a
  single attrset, and each one kept the full argument list, so `deadnix` printed ~20 warning blocks
  on every commit. All 21 files now declare what they use plus `...` (the aggregator still passes
  the full set); `lib.nix`'s `textCheckSource` existed only for the four deleted text guards and is
  gone.
- **`music` left the lint suite** (14 → 13 gates): it ran `just music-selftest`, which builds
  `.#music-index-tools` and `.#music-ai-libs` and runs their selftests before every commit — the
  same suites both repositories run in their own CI. `just music-selftest` stays as a manual recipe.

## The rule for the next check

A flake check exists only when all three hold:

1. it guards a bug that actually happened (name the incident in the header, as the kept ones do);
1. neither the build nor a lint gate expresses it — a text rule belongs in `just lint`, which is the
   gate that actually runs on every commit;
1. it is about *this* repository — a contract of another repository's code belongs to that
   repository's `check.nix`.

## Verification

`just fmt`, `just lint` (14 gates, green), `just check` (22 checks, green), and the trantor toplevel
built after the module change.

## Gaps to fix later

1. **`rust-pkgs` has four commits of its own work ahead of `origin/main`, and the new checks sit on
   top of them.** The `rust-pkgs` commit was not pushed because that push would publish someone
   else's pending work; push it when that work is ready. Both new checks build locally
   (`nix build --no-link .#checks.x86_64-linux.local-bin-tools-worktree .#checks.x86_64-linux.local-bin-system-statusline`),
   and the scripts pass against the host's binaries (31 and 18 assertions).
1. **The kept self-tests still cover the deploy path only indirectly.** `build-toplevel-self-test`,
   `eval-gate-self-test` and `flake-bump-own-self-test` are the three that stay because a silent bug
   there breaks a deploy or a lock bump, not a lint report.
