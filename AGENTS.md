# AGENTS usage for this repo

Communication language (hard rule)

- The user (neg) cannot read Chinese at all. NEVER write Chinese in chat replies, commit
  messages, UI copy, or any file they read. Upstream dsh bundles may contain Chinese strings we
  did not write; do not copy them into replies.
- The user's language is Russian. Chat replies are Russian; documentation and code comments are
  English only. Do NOT create `*.ru.md` / `*.ru.mdown` / `*.ru.markdown` files, do NOT write
  documentation prose in Russian in any file, and do NOT translate English docs into Russian. When
  in doubt: Russian for chat, English for docs.
- Code comments (Nix, Lua, Bash, Rust, ...) and commit messages are English only: an English
  imperative subject and an English body.
- `just lint` runs the `markdown-language` gate (`tooling/checks/devchecks/`) over git-visible `*.md`
  and rejects CJK and Cyrillic. Keep docs English.

Scope

- Applies to the entire `/etc/nixos` tree. Prefer the existing structure (`modules/`, `hosts/`,
  `modules/user/nix-maid/`) and the surrounding style.
- Nested `AGENTS.md` files exist under `modules/`, `overlays/`, `secrets/`,
  `secrets/home/`, `hosts/`. Read the nearest one before touching that subtree; nested rules win
  where they conflict with this file.

Quick Commands

- Format: `just fmt`. Lint: `just lint` (shell, Markdown and syntax gates). Flake checks:
  `just check` (`nix flake check -L`: every output evaluated, every check built locally, the
  checks' tools substitutable). From-scratch proof of the toolchain: `just check-source`.
  Package build gate: `just check-packages [names...]` builds every non-default
  `packages.<system>.*` attr (or the named ones); `just check` only evaluates them, so run
  this after touching `overlays/`, `flake/packages.nix` or a package pin.
- Build only:
  `rom build .#nixosConfigurations.trantor.config.system.build.toplevel -- --out-link result`
  (substitution on; use `--option substitute false` only for a one-off debug build or while
  `sing-box-proxy` is down).
- Update pins: `just update` (`tack update`); own repositories: `just bump-own` (the weekly timer
  does this on trantor; aurora included, and a moved aurora pin must build). `--all` adds
  `nix-optimized`, whose next switch recompiles Nix for hours. Pins live in `.tack/pins.toml`, the
  lock is `.tack/pins.lock.json`; `nix flake update` and `--override-input` do not apply.
  `just update-proxy` runs the same with `HTTPS_PROXY` pointed at the local HTTP proxy (10812):
  tack has no `--proxy` flag and rejects `socks5h`, so that is the only proxy form it accepts.
- Seed a blocked fixed-output source: `just seed`.
- GC: `sudo nix-collect-garbage -d && nix-collect-garbage -d` — destructive, ask first.
- Never `sudo nixos-rebuild switch`: its build runs as root, which cannot fetch the private
  `aurora` pin (the URL is `git+ssh`, resolved by git under the user's config; root has neither
  the key nor `url.git@github.com:.insteadOf`, so it dies with `error: Failed to fetch git
  repository ...`). Use the rollout paths below.

Automatic rollout (OFF)

- `features.security.agentSwitch` and `features.system.rolloutWatch` are **off** on trantor
  (`hosts/trantor/default.nix`): no root unit, no polkit rule, no watcher timer, no
  `nixos-agent-switch` binary. A commit on `main` stays local; activation is the explicit,
  password-gated `just switch-sudo`. `just agent-switch` and `just deploy` fail while the flags are
  off — the unit they start does not exist. Do not "fix" that by inventing another passwordless
  path: an agent asks the human to run `just switch-sudo`.
- The flags trade against a known risk: with them on, anything that can write `/etc/nixos` can
  install a root unit, and the verified-artifact gate keeps accidents out, not an adversary.
  Re-enabling means flipping both flags and switching once by hand; the mechanics are in
  `.agent/workflows/rebuild.md`.
- When it is on, the watcher takes a clean `main` every two minutes, runs `just check-fast`,
  builds the toplevel and starts `nixos-agent-rollout.service` with the verified store path. It is
  a **user** timer: check it with `systemctl --user is-enabled nixos-rollout-watch.timer`; the
  system manager has no unit of that name.
- Changes under `secrets/`, `modules/system/net/vpn/`, `modules/security/`, the rollout/eval-gate
  modules and `.tack/` are among the risky paths (`features.system.rolloutWatch.riskyPaths`) that
  are reported, never auto-deployed: those need `just switch-sudo`.
- `flake-bump-own.timer` commits `.tack/` weekly (Sunday 04:00). With the watcher off that commit
  waits for the next manual switch.
- Details, journal commands and the pause switch: `.agent/workflows/rebuild.md`.

Rollout

- Human path, and the only one today: `just switch-sudo`. It builds with the invoking user's
  credentials and activates through sudo, which prompts: `sudo` does not accept the ssh-agent key
  (`security.pam.sshAgentAuth` is off, see `modules/security/default.nix`), and the passwordless
  switch mechanism is off with the flags above.
- `just deploy` is the polkit path — `pleamar-sync` and `hooks-ensure`, the same build, then
  `just agent-switch`; it is what the `rebuild` scratchpad (`Super+Shift+N`) runs, and it fails
  while the flags are off.
- Agent path, only with `features.security.agentSwitch` enabled: `just agent-switch "$(readlink -f
  result)"`. It writes the verified toplevel to `.agent/switch-request` and starts the root-owned
  `nixos-agent-rollout.service`, which re-builds the flake as the main user, refuses when the tree
  builds a different toplevel, activates only the verified path as root, and logs HEAD, the
  dirty-file list and the artifact to the journal (`journalctl -u nixos-agent-rollout`; the work
  unit is `nixos-agent-rollout-work`).
- Neither `deploy` nor `switch-sudo` runs `check-eval`: the build evaluates the toplevel and fails
  at the same stage. Use `just check-eval` by hand after touching `checks/`, `overlays/` or a
  devShell; `just check` remains the gate of record.
- Agent order: clean/intentional `git status` (the tree is what gets activated) → `just fmt` →
  `just lint` → build the closure → verify what `result` contains → commit (see "Committing"; with
  the watcher running, the commit is the deploy request) → `just agent-switch "$(readlink -f
  result)"` only when the artifact must go live before the next tick or the tree still carries
  someone else's uncommitted work.
- The mechanism is deliberate: a NOPASSWD `nixos-rebuild` entry would be passwordless arbitrary
  root whose target lives in the user-writable `/etc/nixos`. The polkit rule allows only `start` of
  that one unit. The tradeoff is known: whoever can write the flake can request a switch. Never ask
  for the password.
- `features.security.tpmSudo` is off (the flag is commented in `hosts/trantor/default.nix`);
  `/dev/tpmrm0` exists, so enabling it is a real option. Enabling it also requires
  `features.security.tpmSudo.authorizedKeys` with the TPM public key; ordinary SSH login keys are
  rejected.

Project Structure

- `flake.nix` — entry point (NixOS + the nix-maid user layer), no inputs of its own; `.tack/` —
  the pins (`pins.toml`), their lock (`pins.lock.json`) and the tack resolver; `flake/` — helpers
  (`nixos.nix` with host discovery, `checks/`).
- `modules/` — system modules by domain; feature flags in `modules/features/<domain>.nix`.
- `hosts/trantor/` — host glue: `host.nix` (eval descriptor), `hardware.nix`/`hardware/`,
  `networking.nix`, `services/`, `filesystems.nix`, the `notify-*`/`telegram.nix` units and
  `unbound-hosts.nix`.
- `overlays/` — the host package set (domain overlays and `default.nix`); the remaining
  `~/.local/bin` launchers live under `modules/user/nix-maid/cli/local-bin/`, and the music-AI
  launchers are rendered from the pinned `music-stack` input's `libs/` (development checkout
  `~/.local/src/nix/music-stack/libs`).
- `lib/` — shared helpers (`opts.nix`, `neg-helpers.nix`, `systemd-user.nix`, ...); `secrets/` —
  SOPS; `files/` — config files.
- `tooling/` — linters/formatters (`config/`), the repo gates and their tests (`checks/`), and the
  build/eval/maintenance helpers (`scripts/`); `.agent/workflows/` — step-by-step procedures (no
  overviews or generated maps); `.githooks/` — hooks (`just hooks-enable`, currently enabled).
- `result`, `nix/` and `viz/` are gitignored build/local outputs — never commit them.
- The pleamar shell is its own repo, consumed as a `git+file:` pin on
  `~/.local/src/nix/pleamar-config`: scene links are live, module/worker code needs a commit plus
  `just pleamar-sync` (`just deploy` runs it).
- The dsh plugins live in `github:neg-serg/dsh-plugins` (30 packages); the host keeps the roster
  and the two third-party forks (`dsh-plugin-recall`, `dsh-plugin-vetting`).
- Neovim config is `github:neg-serg/nvim-config` at `~/.local/src/nix/nvim-config`, linked live into
  `~/.config/nvim`; deliberately not a flake input.
- More packages live outside this tree, each in its own repository. The authoritative list is
  `overlays/AGENTS.md` plus the own pins in `.tack/pins.toml`; do not copy a recipe back in, and do not
  maintain a second list here that will drift.

Feature Flags

- Declare flags in `modules/features/<domain>.nix`; read one with
  `just flag features.cli.yazi.enable`.
- Parent/child composition is read-time: `config.lib.neg.enabled "<path>"` requires every
  enabling ancestor and the edges in `lib/feature-requires.nix`. Gate modules with it; do not
  read `config.features.<flag>.enable` directly or add `mkForce` composition.
- Each host declares its excluded domains in `hosts/<host>/host.nix`; trantor excludes only
  `appimage`, and `llm` is active. Warn the user before touching `appimage`.

Nix style: `pkgs.*` lists

- Every non-obvious `pkgs.<name>` in a package list gets a short comment about its role, not
  marketing copy:
  - `pkgs.supercollider # SuperCollider IDE and audio engine`
- Keep changes minimal and focused; avoid drive-by refactors and mention unrelated issues
  separately.

General guidance

- Document behavior where it lives: module header comments, `mkOption` descriptions, and comments
  next to non-obvious code (the why, invariants, gotchas) in English. `.agent/workflows/` holds
  procedures only; fold single-module knowledge into the code.
- Keep comments short: a header is at most ~4 lines, a block at most ~6, and a comment that restates
  the next line is deleted. No narrative history, no benchmark or model tables, no design essays —
  keep the invariant, the exact command, the upstream reference and the number a decision depends
  on. A stale comment (a path, a recipe, a count that no longer exists) is worse than none: check
  it with `rg` before keeping it.
- Before committing: `just fmt`, `just lint`, `just check`; never commit unformatted or failing
  changes (which gate applies to which change is in "Committing"). The `commit-msg` hook enforces
  an ASCII subject with a `[scope] ` prefix.
- For WireGuard/VPN host-vs-user patterns, see `git log` and the comments in
  `modules/system/net/vpn/`.
- Lookup discipline: start from the error or output that names the failure, then query narrowly
  (`... | rg -A3 '<key>'`); a full docs dump costs more than the fix it was meant to make safe.
- AGENTS.md is the contract. README and `.agent/workflows/` must not contradict it; when a command
  or path changes, update all three. Installed skills are pointers, not overrides: if one
  contradicts this file, this file wins.

Debugging and answers

- No fixes without a root cause: reproduce the exact symptom and build a tight red/green command
  before reading code or proposing a fix. See `.agent/workflows/debugging.md`; verify by
  execution, never by inspection.
- Every sentence is a fact, a decision, or a risk; assume a technical reader and state uncertainty
  and tradeoffs. For a change or judgment call use: Problem — what is wrong; Decision — action and
  why; Check — what can break and how it is verified; Next — concrete action.
- Default to action and resolve ambiguity from repo conventions. Ask only for materially different
  tradeoffs. Always ask before touching `secrets/`, destructive/irreversible operations (GC,
  deleting generations, removing modules/packages), and network/VPN/WireGuard changes.

Research and secrets

- Prefer primary sources and cite the URL where the claim is used; do not search for content you
  can read directly (known repos, official docs, arXiv pages).
- Never print tokens, keys, passwords or decrypted SOPS values; mask them (`sk-***abcd`). Plaintext
  never enters the repo or chat. Read `secrets/AGENTS.md` before touching that subtree.

Tooling

- Prefer `rg`, `fd`, `bat`, `jq`, `eza`, `delta`, `sd`, `hyperfine` over legacy coreutils; use the
  DSH-native `read`/`rg`/`glob` tools before shelling out. Details: skill `golden-tools`.

Desktop automation (hard rules)

- The browser tool is not used and there is no headless chromium on this host: GUI work goes
  through the `desktop` tool. The one CDP exception is the rutracker workflow's live Vivaldi
  session (skill `rutracker`); do not build new CDP automation.
- Never drive the pointer with raw `ydotool`/uinput: clicks, drags and scrolls go through the
  `desktop` tool. A hand-rolled `ydotool click 0x40` is button-down only and can leave the left
  button stuck; release it with `ydotool click 0x80` or
  `systemctl --user restart ydotoold.service`.
- Screenshots stay local (local vision model). Downscale 4K captures before vision:
  `magick shot.png -resize 1280x small.png`.

Builds and substitution

- `cache.nixos.org` is unreliable directly and answers through the sing-box SOCKS5 proxy, which
  `nix-daemon` uses (`features.net.nixDaemonProxy`); root's `/root/.config/nix/nix.conf` is pinned
  to the same cache by tmpfiles (`modules/nix/settings.nix`). The main user's client is pinned the same
  way through nix-maid (`modules/user/nix-maid/sys/nix.nix`). That client list only matters for
  builds that do not go through the daemon: `trusted-users` is `root` only, so nix-daemon ignores a
  client-specified `--option substituters` (with a warning) and keeps its own pin, which is the same
  `cache.nixos.org`. `just check` and `just check-fast` still pass the option; it is one warning
  line, not a failure. Deploy targets substitute.
- The same trust boundary means `--option sandbox false` is ignored for the login user:
  `tooling/scripts/nix-seed-fods.sh` (behind `just seed`) detects that and prints the `sudo env
  http_proxy=... nix build --option sandbox false` line to run for a fixed-output derivation whose
  fetch only works on the host network.
- `just check-source` and `just flag` pass `--option substitute false`; `just check`, `check-fast`
  and the deploy/switch targets do not. `just check` keeps substitution on because its checks take
  tool *outputs* from nixpkgs, not a toolchain (the build-graph bill of the 24 checks is in the
  `Justfile`). Use `just check-source` for the deliberate from-scratch proof and whenever the proxy
  is down (stalled lookups cost minutes).
- Sandboxed builds have no network: prefetch blocked sources with `just seed`
  (`tooling/scripts/nix-seed-fods.sh`).
- In a sandboxed agent session bare `nix` works through `modules/user/nix-maid/cli/local-bin/bin/nix` →
  `~/.local/bin/nix`, which keeps the fetcher cache writable; outside a sandbox it is a
  passthrough. Guard: the `nix-wrapper` gate in `tooling/checks/devchecks/` (flake check
  `nix-wrapper-guard`).

Privileges

- Passwordless sudo is limited to the entries in `modules/security/default.nix`: `systemctl
  start/stop xray` (with sudo's `""` exact-arguments marker), `reboot`, `poweroff`, `suspend`,
  `dmesg`, `ryzenadj`, `gpu-oc`, `glm-usbmon-priv`. Everything else prompts, `sudo -n` included.

Committing

- A verified change is committed in the same session, without asking. "Should I commit?" is not a
  question an agent asks: uncommitted work is work the watcher will not deploy, the next session
  cannot tell it from someone else's, and a later `git checkout` can discard it. Commit it.
- Commit explicit paths (`git commit -- <paths>`), never a bare `git commit`, `git add -A` or
  `git commit -a`: the tree *and* the index may hold another agent's or the user's work in
  progress.
- One scope per commit; split unrelated changes even when one session found them together.
- Gates first: `just fmt`, `just lint`, and `just check` for anything the flake evaluates
  (`modules/`, `hosts/`, `overlays/`, `checks/`, `flake.nix`). Comment-only, documentation-only
  and `scripts/`-only changes do not change the evaluation, so `just fmt` + `just lint` are their
  gate. A failing gate is reported, never committed around.
- A commit is not a switch. The rollout watcher is off on trantor, so a commit stays local and
  activation is the explicit `just switch-sudo` (password). Agents hand that step to the human.
- Ask before committing only when the commit must leave the host (`git push`) or when the user
  asked to stop at the patch.

Commit style

- Use a bracketed scope prefix consistent with history: `[media/audio] ...`, `[hosts/trantor] ...`,
  `[docs] ...`.
- Common scopes: nixpkgs, flake, core/*, hosts/<hostname>, dev/*, cli/*, hardware/*, media/*,
  servers/*, modules/*, overlays/*, security, tooling, docs, ci, refactor.
- Imperative, short, specific, no trailing period.
- Examples:
  - `[media/audio] Add SuperCollider live-coding stack`
  - `[hosts/trantor] Tune cooling profile`
  - `[docs] Document audio creation stack`
