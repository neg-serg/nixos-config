# 2026-12-02 — the same two defects swept out of the other own repositories

The extraction kept finding the same pair: a flake whose comment says it copies the host's nixpkgs
revision while pinning a week-old one, and a repository that has checks but nothing that runs them.
Both were still present elsewhere — nine pins and six missing workflows, in two batches.

## Pins moved to the host revision (`113c6169`)

| repository        | commit    | old pin   |
| ----------------- | --------- | --------- |
| `dsh-plugins`     | `28dda9e` | `2786a2a` |
| `llm-proxy`       | `4b25a9a` | `2786a2a` |
| `music-ai-libs`   | `22d2034` | `2786a2a` |
| `nightjob`        | `3a6de3d` | `2786a2a` |
| `nix-optimized`   | `8a88fed` | `2786a2a` |
| `telegram-notify` | `a105227` | `2786a2a` |
| `tgchat-rs`       | `278c725` | `2786a2a` |
| `sing-box-proxy`  | `fc4d3fd` | `2786a2a` |
| `tint`            | `c33820e` | `c5688f7` |

Each bump was verified with `nix eval` over every package `drvPath` and with `nix flake check`
before it was committed. All of them are consumed with
`inputs.<name>.inputs.nixpkgs.follows = "nixpkgs"`, so the host derivations cannot change —
confirmed below. The four repositories without a local checkout (`telegram-notify`, `tgchat-rs`,
`sing-box-proxy`, `tint`) were cloned into `/tmp` and pushed from there; their recipes build from a
fileset that excludes the flake, so a flake-only commit cannot change the source store copy.

Left alone on purpose: `aurora` pins `7fd4004d` with the different claim "the rev the host's package
set was measured with" and its CI builds the player; `aurora-plugins`, `dsh-app` and `genlc` track
`nixos-unstable`, whose `flake.lock` already pins a revision; `rsmetrx` names the `nixpkgs` branch
without a revision in `flake.nix`, so its lock is the pin.

## CI added

| repository       | gate                            | why                                                                  |
| ---------------- | ------------------------------- | -------------------------------------------------------------------- |
| `music-ai-libs`  | `nix flake check -L`            | build plus the stdlib suite: seconds, no torch, model or GPU         |
| `nightjob`       | `nix flake check -L`            | build plus the stdlib suite: no ROCm device needed                   |
| `dsh-app`        | `nix flake check --no-build -L` | the check is the full npm build (minutes), evaluation is the gate    |
| `aurora-plugins` | `nix build -L .#default`        | dependency-free Rust workspace; the build runs the tests (`doCheck`) |
| `sing-box-proxy` | `nix build -L .#default`        | wrapped controller script: a renamed helper or bad path fails        |
| `rsmetrx`        | `nix build -L .#default`        | the crate is built by cargo through the flake                        |

All six runs are green.

## What the new CI found

1. **`dsh-app`'s checks had never evaluated.** `forAllSystems` hands the lambda a package set, but
   the check named it `system` and indexed `self.packages.${system}` with it, so `nix flake check`
   died with "expected a string but found a set". `nix build .#default` never noticed, because
   `packages` used the lambda correctly. Fixed in `91af7e9`.
1. **`telegram-notify`'s `tests::alert_sender_uses_stdin_not_argv` is flaky.** The pin commit's CI
   failed it with "Text file busy (os error 26)" — a fixture script is executed while another thread
   still has it open for writing — and the rerun passed. Not a regression of the bump; the race is
   in the test fixture (`src/crashloop.rs`) and wants an atomic write-then-rename or a serialized
   fixture.

## Host

`flake.lock` re-locked to the nine new heads. The toplevel stays
`fkr4bql4g0nd3dlc9k50ri0n9cn5wa7c-nixos-system-trantor-26.11.20261129.113c616` — no rebuild, no new
closure path. One repository-side derivation moves: `neg.llm-proxy` (`e5a2…` → `qw34…`), because its
`package.nix` copies the whole repository tree as `src`; same content, and it is not part of the
system closure.

## Gaps to fix later

1. **`libreqos-config` still pins `2786a2a` and has no CI.** It is a separate machine's
   configuration; nothing in this tree can verify it, so it needs its own session on the router
   host.
1. **`pleamar-config`** is consumed as a `git+file:` input (live editing) and tracks
   `nixos-unstable` through its lock; its working tree has commits that never reached the remote, so
   it was not touched.
1. **`aurora`'s checkout** is behind `origin/main` with two commits that never reached the remote —
   the user's working tree, deliberately left alone.
1. **`hyprscratch` and `nixos-sources` have no workflow.** The first is a fork whose build wants a
   compositor; the second is a release-only repository.
