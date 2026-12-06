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
1. **`telegram-notify`'s sender tests were flaky.** The pin commit's CI failed
   `tests::alert_sender_uses_stdin_not_argv` with "Text file busy (os error 26)" and the rerun
   passed; reproduced locally at 2/300 runs (and 11/600 across the two binaries) before it was fixed
   — see the follow-up below.

## Host

`flake.lock` re-locked to the ten new heads. The input bumps themselves left the toplevel
byte-identical: `fkr4bql4g0nd3dlc9k50ri0n9cn5wa7c-nixos-system-trantor-26.11.20261129.113c616`. One
repository-side derivation moved: `neg.llm-proxy` (`e5a2…` → `qw34…`), because its `package.nix`
copies the whole repository tree as `src`; same content, and it is not part of the system closure.

The rollout watcher then activated that tree by itself (journal 13:45): `/run/current-system` is
`fkr4bql…`, so the extraction and the pin bumps are live.

## Gaps to fix later

1. **`libreqos-config` still pins `2786a2a` and has no CI.** It is a separate machine's
   configuration; nothing in this tree can verify it, so it needs its own session on the router
   host.
1. **`pleamar-config`** is consumed as a `git+file:` input (live editing) and tracks
   `nixos-unstable` through its lock; its working tree has commits that never reached the remote, so
   it was not touched.
1. **`hyprscratch` and `nixos-sources` have no workflow.** The first is a fork whose build wants a
   compositor; the second is a release-only repository.

## Follow-up (later the same day)

- **The flaky sender spawn is fixed** (`telegram-notify` `09469dc`). Root cause: `exec` answers
  `ETXTBSY` when the fixture script is open for writing somewhere — one thread writes it, another
  forks a child, and the child keeps the inherited write descriptor until its own exec finishes. The
  condition is transient, so one helper retries it with a short backoff and leaves every other error
  alone; it covers all four spawn sites (`crashloop` and `zfs-watch` senders, the shared sender used
  by the reminder tests, and the curl post). 600 stress runs at 32 threads: 0 failures, against 2
  and 11 before. The host re-locked to `09469dc`, which rebuilds the package, so the next toplevel
  is `bk6p061slmkcmn034zddf7k5r67vydqh`.
- **`aurora`'s checkout was rebased and pushed.** The two local commits
  (`[player] Make the artist a facet link`, `[ui] Keep links lit when row hover is off`) sat on the
  pre-extension `origin/main`; rebasing onto `a9f9fe66` was clean and the branch went out as
  `abdc4253`.
- **The rustup linker was broken, and that was the real cause of the red CI.** Every
  `~/.rustup/toolchains/*/.../gcc-ld/ld.lld` is a script that execs
  `/nix/store/<rustup>/nix-support/ld-wrapper.sh` with the store path of the rustup that *installed*
  the toolchain. Today's switch changed that path and garbage collection removed the old one, so
  every rustup build died with `ld returned 127` while cargo said only "linking with `cc` failed":
  aurora's fuzz, Android and build-gate jobs, and the pre-commit gate here.
  `scripts/dev/repair-rustup-linker.sh` (`just repair-rustup-linker`) rewrote the wrappers to
  resolve the live rustup at run time; after it, a trivial `rustc` build and both toolchains link
  again, and aurora's Android and fuzz jobs went green on the next run. The script and its recipe
  were removed on 2026-12-06; if this recurs, rewrite each `gcc-ld/ld.lld` to resolve the live
  rustup the same way.
- **`aurora`'s build gate skips the scene harvest without a display** (`381293c6`). The runner has
  the daemon and the GPU but no compositor connection, and the scenes died with "neither
  WAYLAND_DISPLAY nor WAYLAND_SOCKET nor DISPLAY is set" — a failure for a check that could not run.
  The harvest now exits 3 like it does without a GPU, so the gate says "skipped"; the socket is what
  is checked, so a stale `WAYLAND_DISPLAY` after a session restart is covered too.
