# Repository development helpers for NixOS workflows
set shell := ["bash", "-cu"]
# Shebang recipes are written to a temp dir first. The default ($XDG_RUNTIME_DIR/just)
# is not writable from a sandboxed runner (dsh workspace-write), where it fails with
# "Permission denied ... /run/user/<uid>/just/just-XXXX" and takes `just lint` —
# and with it the git hooks — down with it. /tmp is writable in and out of a sandbox.
set tempdir := "/tmp"

# Repository root for the repo-wide recipes. Every recipe run evaluates this
# backtick, so it falls back to the invocation dir when not in a git repo.
repo_root := `git rev-parse --show-toplevel 2>/dev/null || pwd`
# Shared invocation of scripts/dev/nix-seed-fods.sh: called directly from the
# deploy recipes rather than through `just seed`, because a nested `just` needs a
# writable runtime dir and dies in a sandboxed runner.
seed_fods := "bash " + repo_root + "/scripts/dev/nix-seed-fods.sh"
# The music-AI operations (venvs, models, GPU swap, index/tags refresh) live in
# github:neg-serg/music-stack. The recipes below call the live checkout, so an
# edit there applies immediately; the weekly timer reads
# scripts/music-refresh.sh from the pinned flake input instead.
music_ops := env("HOME") + "/src/nix/music-stack/scripts"
# The dsh session-format diagnostic lives in github:neg-serg/dsh-app; the recipe
# runs the live checkout, like the music operations.
dsh_app := env("HOME") + "/src/nix/dsh-app"
# Nix flags for the deploy builds and the check gates: pin the client
# substituter list instead of inheriting it. /etc/nix/nix.conf ends with the
# installer's `extra-substituters = https://install.determinate.systems/`, which
# lands after `!include nix.custom.conf`, so `nix.settings.substituters` cannot
# remove it and the daemon-side NIX_CONFIG pin (modules/nix/settings.nix) does
# not reach a build started by this user: the client's list is what the daemon
# uses. That cache answers 404 in ~0.28 s for every path cache.nixos.org serves
# (10/10 sampled 2026-12-01), so each path a gate or deploy has to look up pays a
# request that can only fail. `preflight` carries the same pin for the same
# reason. The systemic fix is the user config in
# modules/user/nix-maid/sys/nix.nix; these flags keep the gates correct on a
# tree whose user config is not installed yet (the switch that installs it, a
# scratch checkout, a fresh home).
substituter_pin := "--option substituters https://cache.nixos.org/"

# Release-backed inputs for the unbound hosts generator. The exact bytes live
# outside the repo; every recipe verifies the pinned digest before using them.
nixos_sources_v1 := "https://github.com/neg-serg/nixos-sources/releases/download/v1"
malw_hosts_sha256 := "7401731f47e6987d605343cf78c0a93ce6d3e1c3608786b795f0de5507bd0b25"
malw_allow_sha256 := "358ae4674028e293a8b3145b10f872e36ff2571a388601023ee12bceb939adca"

# --- System Management -----------------------------------------------------------

# Seed missing fixed-output sources (tarballs, patches) through the SOCKS5 proxy.
# Builds are sandboxed into a private network namespace, so a proxy on 127.0.0.1
# is unreachable from inside a fetch, and nixpkgs' `impureEnvVars` (http_proxy,
# all_proxy, ...) are filled from the nix-daemon's environment, not the
# caller's. This downloads the sources client-side instead: the expected
# fixed-output store paths appear, and the real build needs no network at all.
# Needed because cache.nixos.org, download.qt.io and friends are blocked here.
# Usage: just seed [host]
seed host="trantor":
    {{seed_fods}} \
      ".#nixosConfigurations.{{ host }}.config.system.build.toplevel" \
      --option substitute false

# Rewrite the rustup toolchains' ld.lld wrappers to resolve the live rustup.
# nixpkgs' rustup writes each wrapper with the store path of the rustup that
# installed the toolchain; a switch plus GC removes that path and every rustup
# build then dies with `ld returned 127` while cargo says only "linking with cc
# failed". Run it when a rustup build starts failing that way — the CI runner
# shares this ~/.rustup and needs it too.
repair-rustup-linker:
    bash "{{repo_root}}/scripts/dev/repair-rustup-linker.sh"

# Rebuild and switch to the new system configuration.
# The build runs through rom (the build-graph monitor installed by
# modules/tools), so the rebuild scratchpad gets the dependency tree instead of
# raw nix output; `--` separates rom's own flags from the ones passed to nix.
# No eval gate of its own: the build evaluates the toplevel and reports a broken
# flake at the same stage with the same error and a non-zero exit, while
# `just check-eval` spends a second full evaluation of every other flake output
# — ~3 s on a dirty tree, the normal case — on attributes that no activation
# reads. `just check` stays the gate for changes to checks/, overlays/ and
# devShells.
# Usage: just deploy [host]
deploy host="trantor": pleamar-sync hooks-ensure
    #!/usr/bin/env bash
    set -euo pipefail

    # Build system closure with network tuning
    bash "{{repo_root}}/scripts/dev/build-toplevel.sh" "{{repo_root}}" "{{ host }}"
    out="$(readlink -f result)"

    # Activate through the same narrow polkit path as `just agent-switch`:
    # nixos-agent-rollout verifies the artifact and runs nix-env --set plus
    # switch-to-configuration as root, with NIXOS_INSTALL_BOOTLOADER=1. No
    # sudo and no password prompt — polkit lets the main user start exactly
    # that one unit.
    just agent-switch "$out"

# Deploy with maximum verbosity (logs + verbose). Same split as `deploy` and
# `switch-sudo` — Nix's own logs on the terminal, root only for the profile
# and the activation — so it does not hit the root-side fetch described above.
deploy-debug host="trantor": hooks-ensure
    #!/usr/bin/env bash
    set -euo pipefail

    # Use the same memoized evaluation and artifact assertion as the normal
    # deploy, but ask rom for its full logs and Nix's verbose output.
    bash "{{repo_root}}/scripts/dev/build-toplevel.sh" "{{repo_root}}" "{{ host }}" --verbose
    out="$(readlink -f result)"

    # Activate through the same narrow polkit path as `just agent-switch`:
    # nixos-agent-rollout verifies the artifact and runs nix-env --set plus
    # switch-to-configuration as root, with NIXOS_INSTALL_BOOTLOADER=1. No
    # sudo and no password prompt — polkit lets the main user start exactly
    # that one unit.
    just agent-switch "$out"

# Refresh the git+file: flake input of the shell after committing in its checkout.
#
# The deployed scene links point at the checkout (live), so a scene edit needs
# nothing here. The module and worker sources come from the pinned revision
# instead, and a new commit is invisible to the build until the lock follows it.
# `deploy` runs it first, so it stays off the hot path: a checkout whose HEAD is
# already the locked revision is a no-op (no `nix flake lock`, no re-evaluation).
#
# The update goes through `--override-input` with the checkout's HEAD spelled
# out, not through `--update-input`: nix 2.35 refuses to lock a dirty git+file
# input at all ("unlocked input"), and --allow-dirty-locks only makes it write
# an *unlocked* entry, which would drop the pinned revision. An explicit rev
# locks the committed HEAD either way — verified that the resulting lock
# evaluates with no hash mismatch — so uncommitted scene work in the checkout
# no longer breaks `just deploy`.
pleamar-sync:
    #!/usr/bin/env bash
    set -euo pipefail
    repo="$HOME/src/nix/pleamar-config"
    head_rev="$(git -C "$repo" rev-parse HEAD)"
    locked_rev="$(jq -r '.nodes["pleamar-config"].locked.rev // empty' "{{repo_root}}/flake.lock")"
    if [ "$head_rev" = "$locked_rev" ]; then
      exit 0
    fi
    nix flake lock --override-input pleamar-config "git+file://$repo?rev=$head_rev"

# Alias for deploy
switch host="trantor":
    just deploy {{ host }}

# Manual switch: build as the invoking user, hand the profile and the activation
# to root through sudo.
#
# This is the fallback when the agent rollout is off, not activated yet, or the
# change *is* the mechanism. It used to be `sudo nixos-rebuild switch`, which
# cannot work on this host any more. `aurora` is a private `git+ssh` flake input,
# and the build under `sudo` runs as root, which has no way into that
# repository. The fetcher also clones a git input on every evaluation — root's
# per-user fetcher cache stays empty even after the user built the same tree, so
# a user-side prefetch does not help it — and the run died with
#
#   error: Failed to fetch git repository 'ssh://git@github.com/neg-serg/aurora'
#
# (journal 2026-11-26 17:15:48, twelve seconds in; the same failure hit the
# agent unit on 2026-11-25 before its script carried `netcat`). Keeping the
# build with the user is also the split `nixos-rebuild` makes internally and the
# one modules/security/agent-switch.nix keeps: root never evaluates the
# user-writable flake.
#
# `NIXOS_INSTALL_BOOTLOADER=1` is this host's convention for an activation, the
# same value modules/security/agent-switch.nix passes. It does not gate the
# bootloader step: 26.11's switch-to-configuration runs it on every `switch`
# (switch-to-configuration-ng src/main.rs: `do_install_bootloader` for
# `Action::Switch | Action::Boot`), and the generation's kernels, initrds and
# loader entries are written either way — an earlier comment here claimed a
# kernel would not reach the menu without the variable, which is not true any
# more. What the variable does is reach the builder one level down: with `1`,
# systemd-boot-builder.py forces `bootctl install` (recreating loader.conf)
# instead of the graceful bootctl/varlink update. nixos-rebuild-ng sets it only
# for its opt-in `--install-bootloader`, so this is deliberately stricter than a
# plain `nixos-rebuild switch`.
# Usage: just switch-sudo [host]
switch-sudo host="trantor": hooks-ensure
    #!/usr/bin/env bash
    set -euo pipefail

    # Build as the user: the private input is fetched with this user's key and
    # ssh config, and substitution stays on like in every deploy target.
    bash "{{repo_root}}/scripts/dev/build-toplevel.sh" "{{repo_root}}" "{{ host }}"
    out="$(readlink -f result)"

    # Only the two steps below are root's: the profile directory is root-owned
    # and the activation is what needs the privileges. The build above stays
    # with the user, so this is `sudo nixos-rebuild switch` minus the root-side
    # evaluation that cannot fetch `aurora`.
    #
    # sudo here, not polkit: this is the break-glass path for when
    # nixos-agent-rollout.service or its polkit rule is unavailable — the
    # mechanism is off, not activated yet, or *is* the change. It prompts for
    # the password on purpose (tpmSudo is off and no NOPASSWD entry covers
    # these commands): nothing here grants passwordless root.
    sudo env NIXOS_INSTALL_BOOTLOADER=1 sh -c '
      nix-env -p /nix/var/nix/profiles/system --set "$1"
      exec "$1/bin/switch-to-configuration" switch
    ' sh "$out"

# Cache-status preflight for a rebuild: per host, how much of the *whole closure*
# still has to be built from source and how much can be substituted. Matters here
# because a flake bump that drops a host out of cache means hours of compiling,
# and `just check-source` (deliberately substituter-free) pays the same bill.
# nix-eval-jobs walks the closure (neededBuilds/neededSubstitutes), ~20s per host;
# 2 workers because one NixOS eval peaks at ~3.6GiB.
# The substituter override is not optional (see `substituter_pin`):
# install.determinate.systems (in the default list) stalls 120 s per narinfo, one
# lookup per store path, which turns this into a multi-hour hang.
# default list) stalls 120s per narinfo, one lookup per store path, which turns
# this into a multi-hour hang.
# Usage: just preflight [host]
preflight host="":
    nix-eval-jobs --check-cache-status \
      {{substituter_pin}} \
      --option connect-timeout 15 \
      --workers 2 \
      --select 'cfgs: builtins.mapAttrs (_: c: c.config.system.build.toplevel) cfgs' \
      --flake .#nixosConfigurations \
    | jq -r --arg host "{{ host }}" 'select($host == "" or .attr == $host) | "\(.attr)\t\(.cacheStatus)\tbuild=\(.neededBuilds | length)\tsubst=\(.neededSubstitutes | length)"'

# Agent rollout: activate the /etc/nixos flake without a password. The argument is
# the toplevel the agent already built and verified — the root-owned unit refuses to
# switch when the tree now builds something else (modules/security/agent-switch.nix).
# A successful launcher start is not activation success: this recipe waits for the
# transient worker and returns nonzero unless the requested generation is current.
# Usage: just agent-switch /nix/store/…-nixos-system-trantor-…
agent-switch toplevel: hooks-ensure
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    requested="$(readlink -f -- "{{toplevel}}" 2>/dev/null)" || {
      echo "agent switch: cannot resolve toplevel: {{toplevel}}" >&2
      exit 1
    }
    case "$requested" in
      /nix/store/*) ;;
      *)
        echo "agent switch: toplevel is not a store path: $requested" >&2
        exit 1
        ;;
    esac
    request=/etc/nixos/.agent/switch-request
    mkdir -p /etc/nixos/.agent || exit 1
    printf '%s\n' "$requested" > "$request" || exit 1
    # polkit allows the main user to start exactly this unit, so no sudo here:
    # setuid sudo cannot run inside a session sandbox (no_new_privs).
    # nixos-agent-rollout is the constant unit file; the legacy name only exists
    # until the bootstrap block in modules/security/agent-switch.nix is dropped
    # (it is still the unit the *running* generation knows about).
    if systemctl cat nixos-agent-rollout.service > /dev/null 2>&1; then
      unit=nixos-agent-rollout.service
    else
      unit=nixos-agent-switch.service
    fi
    work_unit=nixos-agent-rollout-work.service
    systemctl start "$unit" || rc=$?
    # The unit only launches the rollout (a Type=oneshot kept running would
    # deadlock the activation that starts it); the work is in the transient
    # work unit. Give systemd-run time to make it visible, then wait for it.
    if [ "$rc" -eq 0 ]; then
      for _ in $(seq 1 15); do
        systemctl is-active --quiet "$work_unit" && break
        [ ! -f "$request" ] && break
        sleep 1
      done
      waited=0
      while systemctl is-active --quiet "$work_unit"; do
        if [ "$waited" -ge 1800 ]; then
          echo "agent switch: timed out waiting for $work_unit" >&2
          rc=1
          break
        fi
        sleep 1
        waited=$((waited + 1))
      done
      active="$(readlink -f /run/current-system 2>/dev/null)" || active=""
      if [ "$active" != "$requested" ]; then
        echo "agent switch: requested $requested, active ${active:-unknown}" >&2
        rc=1
      fi
    fi
    systemctl show -p ActiveState -p ExecMainStatus "$unit" || true
    systemctl show -p ActiveState -p ExecMainStatus "$work_unit" 2>/dev/null || true
    journalctl -u nixos-agent-rollout-work -n 40 --no-pager | tail -n 40
    exit "$rc"

# Show diff between last two generations
diff:
    @files=$(find /nix/var/nix/profiles -maxdepth 1 -name "system-*-link" | sort -V | tail -n 2); \
    nix run nixpkgs#dix -- $files

# Report what the pending configuration is *before* any build or switch:
# channel version, code name, revision and kernel come from a single pure
# evaluation, and the package-level delta comes from the derivation closures of
# the pending toplevel and of the running system (`nix-store -qR` over .drv
# files) — nothing here compiles. Once `result` holds a build, its realized
# closure is diffed against the running system for exact old→new versions, the
# only part that needs the artifact.
# Usage: just pending [host]
pending host="trantor":
    bash "{{repo_root}}/scripts/dev/pending-version.sh" "{{repo_root}}" "{{ host }}"

# Copy the live lazy.nvim lockfile (~/.local/state) into the committed snapshot
# of the nvim-config checkout. Run after :Lazy sync in nvim; shows the diff,
# then commit it in ~/src/nix/nvim-config.
nvim-lock-sync:
    cp "$HOME/.local/state/nvim/lazy-lock.json" "$HOME/src/nix/nvim-config/lazy-lock.json"
    git -C "$HOME/src/nix/nvim-config" diff --stat -- lazy-lock.json

# --- Repo-wide workflows ---------------------------------------------------------
fmt:
    cd "{{repo_root}}" && nix fmt

# Evaluate every flake output and build every `checks.<system>.*` derivation.
#
# Substitution stays ON. A check asserts something about *this tree*; what it
# takes from nixpkgs is tool outputs (grep, gawk, git, jq, sd, just, and
# ShellCheck behind nixos-agent-switch), not a from-source toolchain.
# `--option substitute false` bought no signal the checks test and charged the
# whole build graph for it: 5.7k store paths / ~39 GiB across the 22 checks,
# with GHC, LLVM, clang and rustc among them, all compiled here once nixpkgs
# moves. The checks themselves are never substitutable, so they still build
# locally from the checkout; only their tools may be fetched. Substitution on is
# not an invitation to query the installer's dead cache: the list is pinned with
# `substituter_pin`.
check:
    nix flake check -L {{substituter_pin}}

# Same checks, no substituters: every tool in their build graph is compiled
# here. The deliberate from-scratch proof, and the run that needs no cache
# lookup at all when the proxy is down. Budget hours after a nixpkgs bump.
check-source:
    nix flake check -L --option substitute false

# Same check set as `just check`, but as a parallel queue: nix-eval-jobs
# evaluates every `checks.<system>.*` attr concurrently, nix-build builds only
# what no substituter has yet (`--skip-cached`). Substitution stays ON here —
# the point is throughput, not a from-source determinism proof; use
# `just check-source` when the question is "does it build from scratch".
# `--eval-workers 2`: one NixOS eval peaks ~3.6GiB (see `preflight` above).
# Same substituter pin as `just check`: the watcher runs this on every deploy,
# and an inherited list would cost one dead-cache lookup per build input.
check-fast:
    nix-fast-build --flake .#checks --skip-cached --eval-workers 2 --no-link {{substituter_pin}}

# Full flake eval gate: evaluates every output (checks, packages, devShells,
# apps) without building anything. The deploy recipes do not run it — the build
# they start already evaluates the toplevel and fails at the same stage, and a
# second full evaluation costs ~3 s on a dirty tree (the normal case) for
# attributes the activation never reads. Call it by hand after touching checks/,
# overlays/ or a devShell (or a module only those import); `just check` builds
# the same set and is the verdict of record.
check-eval:
    nix flake check --no-build

# Print the counts advertised by README's "Project Statistics" table. Nothing
# checks them any more: the numbers are decorative, and the pre-commit gate that
# compared them turned every moved file into a README edit.
stats:
    bash "{{repo_root}}/scripts/dev/repo-stats.sh" "{{repo_root}}"

# Probe the Caddy HTTPS entry point and the services behind it (TLS, Basic
# auth, upstream reachability). Run it after a switch that changes
# features.net.caddy or a service's bind address.
check-lan-https *args:
    bash "{{repo_root}}/scripts/dev/check-lan-https.sh" {{args}}

# Commit the pending tree with a message written by the local model
# (`llmctl commit`): message and commit in one step, tracked changes only.
# The writer is the 27B; `--model` names another tier explicitly.
# Several unrelated changes are split into one commit each by default (the
# model groups whole files, never hunks); `--no-split` keeps a single commit,
# `--all` also stages new (untracked) files, `--dry-run` prints the messages
# without committing.
commit *args:
    python3 "{{repo_root}}/modules/llm/llmctl.py" commit --repo "{{repo_root}}" {{args}}

# Every repo gate in one pass. scripts/dev/lint.sh runs them concurrently and
# replays their output in a fixed table order, so the report reads
# top-to-bottom like the serial suite while the work overlaps: LINT_JOBS gates
# in flight (default nproc), PMAP_JOBS per-gate fan-out for the checkers that
# parallelise files (default LINT_JOBS/2, 2..16). A missing tool is a skip with
# a notice; a failing gate is reported and does not cancel the others.
# `--changed` additionally skips gates whose covered file types did not change
# vs HEAD (staged + unstaged); without it the suite checks the whole tree.
lint *ARGS:
    bash "{{repo_root}}/scripts/dev/lint.sh" {{ ARGS }}

# Resolve repo paths by name (see lib/README.md → Which resolver, where):
#   just paths keys files --any  what to write in Nix for files/…
#   just paths keys modules --any
#   just paths refs systemd-user who references it
#   just paths find wl-monitor   fuzzy-pick a file and list its references
#   just paths resolve ../../../lib/x.nix --from hosts/trantor/services/y.nix
paths *ARGS:
    paths --root "{{repo_root}}" {{ARGS}}

# Offline self-checks for the music tooling. Index/similar are Rust binaries
# (stub embedder, no torch/model/venv); the describe payload is still Python and
# needs a numpy-capable interpreter. Manual on purpose: the two owning
# repositories run the same suites in their own CI, so `just lint` no longer
# pays two Nix builds before every commit.
music-selftest:
    #!/usr/bin/env bash
    # The index/similar self-checks are the Rust `music-index`/`music-similar`
    # binaries now (stub embedder: no torch, no model, no venv). They are built
    # from the flake so this works without the tools on PATH; a machine that
    # cannot build them prints a skip.
    set -euo pipefail
    venv_sp=/zero/ai/music-ai/venv-analysis/lib/python3.12/site-packages
    # The payloads come from github:neg-serg/music-ai-libs; build the package so
    # this works without a checkout of it.
    # One build for both payloads (fewer Nix invocations); on failure fall
    # back to separate builds so each payload keeps its own skip behavior.
    if out="$(nix build --no-link --print-out-paths ".#music-index-tools" ".#music-ai-libs" 2>/dev/null)"; then
      idx=$(head -n1 <<<"$out")
      lib=$(tail -n1 <<<"$out")
    else
      idx="$(nix build --no-link --print-out-paths ".#music-index-tools" 2>/dev/null)" || idx=""
      lib="$(nix build --no-link --print-out-paths ".#music-ai-libs" 2>/dev/null)" || lib=""
    fi
    if [ -n "$idx" ]; then
      "$idx/bin/music-index" --selftest
      "$idx/bin/music-similar" --selftest
    else
      echo "music index/similar selftest skipped (nix build .#music-index-tools failed)"
    fi
    if [ -z "$lib" ]; then
      echo "music-describe selftest skipped (nix build .#music-ai-libs failed)"
      exit 0
    fi
    # NumPy probe and the selftest share one interpreter process instead of
    # paying a second Python+NumPy startup for the probe.
    for py in "${MUSIC_AI_SELFTEST_PY:-}" "$HOME/.local/bin/python3.12" python3; do
      [ -n "$py" ] || continue
      command -v "$py" >/dev/null 2>&1 || continue
      if PYTHONPATH="$venv_sp:${PYTHONPATH:-}" "$py" -c 'import runpy,sys;exec("try:\n import numpy\nexcept ImportError:\n sys.exit(42)");sys.argv=[sys.argv[1],"--selftest"];runpy.run_path(sys.argv[0],run_name="__main__")' "$lib/lib/music_describe.py"; then
        exit 0
      else
        rc=$?
        [ "$rc" -eq 42 ] || exit "$rc"
      fi
    done
    echo "music-describe selftest skipped (no numpy-capable interpreter found)"

# Check that all packages in environment.systemPackages have inline annotations
lint-annotations:
    bash "{{repo_root}}/scripts/dev/check-package-annotations.sh" "{{repo_root}}"

# Fail early when the dsh-app checkout is missing: the session-format
# diagnostic lives there now, while the pinned input still builds dsh itself.
dsh-app-check:
    @test -x "{{dsh_app}}/scripts/check-dsh-sessions.sh" || { echo "dsh-app checkout missing at ~/src/nix/dsh-app" >&2; exit 1; }

# Session-format regression gate for the dsh patches. Needs an installed dsh store path.
check-dsh-sessions dsh-path: dsh-app-check
    bash "{{dsh_app}}/scripts/check-dsh-sessions.sh" {{dsh-path}}

# Update the flake lock (all inputs). The agent session sandbox cannot write $HOME
# (Landlock reports it writable but denies the opens), so fall back to the repo-local
# nix cache the way .agent/tmp-nix-cache is already used by the build recipes.
update:
    cache="${XDG_CACHE_HOME:-$HOME/.cache}"; \
    if ( mkdir -p "$cache/nix" && touch "$cache/nix/.probe" ) 2>/dev/null; then \
      rm -f "$cache/nix/.probe"; \
    else \
      cache="{{repo_root}}/.agent/tmp-nix-cache"; \
      echo "update: using repo-local nix cache at $cache" >&2; \
    fi; \
    XDG_CACHE_HOME="$cache" nix flake update

# Bump every published own input, keep each pin only when the toplevel still
# evaluates (aurora's package must also build), and commit flake.lock without
# pushing. nix-optimized is opt-in via --all; rollout-watch reports the commit
# and stops for `just switch-sudo` because the lock is manual-only. The pleamar
# git+file input stays on its manual workflow.
# The trantor timer (features.system.flakeBump) runs this script
# weekly with --allow-skip.
# Usage: just bump-own [--all] [--no-commit] [--allow-skip]
bump-own *ARGS:
    bash "{{repo_root}}/scripts/dev/flake-bump-own.sh" {{ARGS}}

# Search a nix-cache-pin pin for binary-cache hits without touching the tree.
# The CLI edits ./flake.nix of the flake it runs in, so run this from the repo
# root. Pins live in flake/cache-pin.nix; pass extra CLI flags (--plan,
# --check-current, ...) by calling `nix run .#cache-pin-<pin> -- <flags>`.
# Usage: just cache-pin [pin]
cache-pin pin="cachyos":
    nix run ".#cache-pin-{{ pin }}" -- --dry-run

# Apply a nix-cache-pin pin: rewrite the input revision in flake.nix and re-lock
# it. Verify the result (diff, `just check`) before rebuilding anything.
# Usage: just cache-pin-apply [pin]
cache-pin-apply pin="cachyos":
    nix run ".#cache-pin-{{ pin }}"

# Fail early when the music-stack checkout is missing: every music-* recipe
# below runs a script from it, and a bare "no such file" says nothing about why.
music-ops-check:
    @test -d "{{music_ops}}" || { echo "music-stack checkout missing at ~/src/nix/music-stack (the pinned input still feeds the timer)" >&2; exit 1; }

# Re-point the music-AI venv interpreters after a nix-collect-garbage run (the
# venvs symlink to store pythons that have no GC root). --check for a read-only
# status report, --dry-run to preview the actions.
fix-music-venvs *ARGS: music-ops-check
    bash "{{music_ops}}/fix-music-venvs.sh" {{ARGS}}

# Move the music-AI venv from the CUDA torch build to the local ROCm wheel so
# music-embed/music-tags can use the GPU (torchaudio/torchvision are swapped
# with it). --check / --dry-run are read-only; the script's header lists the flags.
music-ai-rocm *ARGS: music-ops-check
    bash "{{music_ops}}/music-ai-rocm.sh" {{ARGS}}

# Create/fill the trained MTG tagger (venv-mtg with essentia-tensorflow) and
# fetch its EffNet/head models; --check/--dry-run are read-only. Feeds
# music-mtg-tags: Discogs-400 styles + Jamendo mood/theme/instrument.
# audio.cpp model files (Audio Flamingo Next GGUF, ~8.7 GiB).
audio-cpp-models *ARGS: music-ops-check
    bash "{{music_ops}}/audio-cpp-models.sh" {{ARGS}}

music-mtg-setup *ARGS: music-ops-check
    bash "{{music_ops}}/music-mtg-setup.sh" {{ARGS}}

# Create/fill the MOSS-Music-8B venv (the model's custom transformers 4.57.1
# code on CPU torch) and fetch its Instruct bf16 weights (18.1 GiB). There is no
# ggml port for it, so the moss-music wrapper runs the reference PyTorch code.
music-moss-setup *ARGS: music-ops-check
    bash "{{music_ops}}/moss-music-setup.sh" {{ARGS}}

music-moss-venv *ARGS: music-ops-check
    bash "{{music_ops}}/moss-music-setup.sh" --only venv {{ARGS}}

# --set thinking|both also fetches the chain-of-thought variant (18.1 GiB each).
music-moss-models *ARGS: music-ops-check
    bash "{{music_ops}}/moss-music-setup.sh" --only models {{ARGS}}

# Recover the RME HDSPe from a stuck playback DMA: stop the graph, PCIe reset,
# hardware mixer init, then start the graph. Finds the function by PCI ID even
# when a failed rebind left it unbound, retries the bind, and restores the
# graph on failure. Sudo prompts inside; the module header explains the failure.
hdspe-reset:
    bash "{{repo_root}}/modules/hardware/audio/hdspe/reset-dma.sh"

# Install chordotomy (beat-aligned chords, key changes, Roman numerals from a
# recording) as a uv tool plus its Beat This! weights; --check/--dry-run are
# read-only. It lives in ~/.local, so no rebuild is needed to use it.
music-chordotomy-setup *ARGS: music-ops-check
    bash "{{music_ops}}/chordotomy-setup.sh" {{ARGS}}

# Refresh every derived music artefact in one incremental pass: MERT index ->
# MTG tags -> mood/genre playlists (the weekly timer runs the same script).
# --check / --dry-run are read-only; the script's header lists the flags.
music-refresh *ARGS: music-ops-check
    bash "{{music_ops}}/music-refresh.sh" {{ARGS}}

# Read-only report on the whole music-AI stack: wrappers, index, tags,
# playlists, models, venvs, GPU and the refresh timer. Prints a to-do list and
# exits non-zero when something needs attention.
music-ai-status *ARGS: music-ops-check
    bash "{{music_ops}}/music-ai-status.sh" {{ARGS}}

# Write the ML mood (and optionally the Discogs style) into the audio files so
# players and MPD search see them; dry run unless --apply is passed, and every
# change is logged to a JSONL file. See docs/howto/local-music-ai.md.
music-apply-tags *ARGS:
    music-apply-tags {{ARGS}}

# Eval one trantor feature flag: just flag features.cli.yazi.enable
flag flag-path="features.cli.yazi.enable":
    nix eval .#nixosConfigurations.trantor.config.{{ flag-path }} --option substitute false

# Memoized `nix eval` in two tiers, keyed on a content hash of the files the
# evaluation reads. Nix's own eval cache cannot help here: a dirty worktree
# changes its fingerprint on every call, so it never hits.
#   just eval-gate        tier A — `config.system.nixos.label`, ~1.3 s cold, ~70 ms
#                         on a hit. The "it still evaluates" signal: the module
#                         tree without instantiating pkgs. Call it after every edit.
#                         Key: the EVALUATION INPUT SET — every *.nix, flake.lock and
#                         the non-Nix files a .nix file names literally (udev rules,
#                         herdr config, sops paths, …), discovered per run. Editing
#                         a doc, a QML or a .plm scene is a HIT; editing any *.nix is
#                         a miss.
#   just eval-gate --drv  tier B — the toplevel drvPath: ~3.7 s cold (down from
#                         ~9.0 s: the evaluation fans out over systemPackages
#                         through Determinate's `builtins.parallel` at
#                         eval-cores 16, and falls back to the plain command when
#                         that primop is missing), ~29 ms on a hit of a clean
#                         tree, ~76 ms on one with ~1700 changed paths. What a
#                         rollout needs. Key: the WHOLE tree. The host disables
#                         preserveFlake, so the old self.outPath rationale is
#                         stale; whole-tree keying remains deliberately
#                         conservative until an evaluation dependency proof
#                         supports a narrower key.
#                         It is built from git's own content addresses (HEAD,
#                         `ls-files -s` blob OIDs, one batched `hash-object` for
#                         every path status calls dirty or untracked) instead of a
#                         whole-tree diff plus a sha256 per file: same
#                         invalidation strength, 6x cheaper on a dirty tree.
#                         `--json` returns {label, drvPath, toplevel, name, system}
#                         from that one evaluation; `--field NAME` picks one, and
#                         `--print-key` prints the key a state hashes to.
# A hit is the stored output of a live eval of exactly that state, never a guess.
# Anything unhashable (unreadable input, unknown file type, unwritable cache dir)
# falls through to a real eval with a notice. Entries live in
# $XDG_CACHE_HOME/nixos-eval-gate/<key>, or in the repo-local .agent/tmp-nix-cache
# when $HOME is not writable (the same fallback `just update` has).
# `--no-cache` forces a real eval, `--verbose` shows tier, key, hit/miss and the
# proof record each answer was stored with.
# Two memoized eval tiers: label (fast) and toplevel drvPath (--drv)
eval-gate *ARGS:
    bash "{{repo_root}}/scripts/dev/nixos-eval-gate.sh" {{ARGS}}

# Regenerate hosts/trantor/unbound-hosts.nix from the local entries plus pinned
# malw-hosts.txt / malw-hosts-allow.txt snapshots in nixos-sources v1.
unbound-hosts:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp/hosts/trantor" "$tmp/files/sources"
    cp "{{repo_root}}/hosts/trantor/unbound-local.txt" "$tmp/hosts/trantor/"
    curl -fL --retry 3 --output "$tmp/files/sources/malw-hosts.txt" "{{nixos_sources_v1}}/malw-hosts.txt"
    printf '%s  %s\n' '{{malw_hosts_sha256}}' "$tmp/files/sources/malw-hosts.txt" | sha256sum --check --status
    curl -fL --retry 3 --output "$tmp/files/sources/malw-hosts-allow.txt" "{{nixos_sources_v1}}/malw-hosts-allow.txt"
    printf '%s  %s\n' '{{malw_allow_sha256}}' "$tmp/files/sources/malw-hosts-allow.txt" | sha256sum --check --status
    cd "{{repo_root}}"
    nix run .#gen-unbound-hosts -- "$tmp"
    cp "$tmp/hosts/trantor/unbound-hosts.nix" "{{repo_root}}/hosts/trantor/unbound-hosts.nix"
    nix fmt

# Freshness gate for the same generated file: reruns the generator against a
# scratch root (local and release inputs are assembled there) and diffs the result, so a
# stale committed file fails here instead of silently keeping old host entries.
# Not wired into the lint pass or the pre-commit hook — it runs a generator, which is slower than
# lint. Run it before committing changes to either source file.
unbound-hosts-guard:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp/hosts/trantor" "$tmp/files/sources"
    cp "{{repo_root}}/hosts/trantor/unbound-local.txt" "$tmp/hosts/trantor/"
    curl -fL --retry 3 --output "$tmp/files/sources/malw-hosts.txt" "{{nixos_sources_v1}}/malw-hosts.txt"
    printf '%s  %s\n' '{{malw_hosts_sha256}}' "$tmp/files/sources/malw-hosts.txt" | sha256sum --check --status
    curl -fL --retry 3 --output "$tmp/files/sources/malw-hosts-allow.txt" "{{nixos_sources_v1}}/malw-hosts-allow.txt"
    printf '%s  %s\n' '{{malw_allow_sha256}}' "$tmp/files/sources/malw-hosts-allow.txt" | sha256sum --check --status
    nix run .#gen-unbound-hosts -- "$tmp"
    if ! diff -q "{{repo_root}}/hosts/trantor/unbound-hosts.nix" "$tmp/hosts/trantor/unbound-hosts.nix" >/dev/null; then
      echo "hosts/trantor/unbound-hosts.nix is stale — run 'just unbound-hosts' and commit it:" >&2
      diff -u "{{repo_root}}/hosts/trantor/unbound-hosts.nix" "$tmp/hosts/trantor/unbound-hosts.nix" | head -40 >&2
      exit 1
    fi
    echo "unbound-hosts.nix is fresh"

hooks-enable:
    git config core.hooksPath .githooks

# Enable the repo hooks when this clone has no core.hooksPath yet. Deploy
# targets and the devshell shellHook call this, so a fresh clone cannot commit
# without the lint/commit-msg gate.
hooks-ensure:
    #!/usr/bin/env bash
    set -euo pipefail
    root="{{repo_root}}"
    if [ -z "$(git -C "$root" config --get core.hooksPath 2>/dev/null)" ]; then
      git -C "$root" config core.hooksPath .githooks
      echo "git hooks enabled (core.hooksPath=.githooks)"
    fi

systemd-status:
    set -eu
    echo "== systemd --user failed units =="
    systemctl --user --failed || true
    echo
    echo "== recent user journal =="
    journalctl --user -b -n 120 --no-pager || true

# AppArmor: what is loaded, in which mode, and what this boot denied.
# Denials in "complain" mode are informational (the daemon was allowed);
# they are the list of rules to add before flipping a daemon to enforce.
# See modules/security/apparmor.nix.
apparmor-status:
    set -eu
    systemctl status apparmor.service --no-pager | head -12 || true
    aa-status || true

# AppArmor denials for this boot, optionally filtered by daemon name
# (`grep -i ""` matches everything — just forbids deeper indentation inside a
# recipe). Two shapes to catch: a real denial is apparmor="DENIED", while a
# complain-mode violation is audited as apparmor="ALLOWED" with a non-empty
# denied_mask — grepping only "DENIED" silently reports nothing in complain.
# The same event is logged twice (bare audit: record, then AVC), so sort -u.
apparmor-denials daemon="":
    set -eu
    { journalctl -b --no-pager -o cat --grep 'apparmor="DENIED"' || true; journalctl -b --no-pager -o cat --grep 'apparmor="ALLOWED"' | grep -E 'denied_mask="[^"]+"' || true; } | sed -E 's/^(audit: type=1400 audit\([^)]*\): |AVC )//' | sort -u | grep -i "{{daemon}}" || true

# just runs each recipe line in its own shell, so this must be one script: the
# old per-line form lost `repo` between lines and died on `set -u` (it never
# deleted anything). The uv/ruff caches are ad-hoc run leftovers in the root.
clean-caches:
    #!/usr/bin/env bash
    set -euo pipefail
    repo=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    find "$repo" -type f -name '*.zwc' -delete || true
    find "$repo" -type d -name '__pycache__' -prune -exec rm -rf {} + || true
    find "$repo" -type f -name '*.pyc' -delete || true
    rm -rf "$repo/.uv-cache" "$repo/.ruff_cache" || true
    : "${XDG_CACHE_HOME:=$HOME/.cache}"
    : "${XDG_STATE_HOME:=$HOME/.local/state}"
    rm -rf "$XDG_CACHE_HOME/zsh" || true

# --- Profiling / Benchmarking -------------------------------------------------

# Eval-time regression guard: median of N plain drvPath evals vs the committed
# baseline; fails above +15%. Run before/after closure-minimization or
# dendritic/import-tree experiments.
# Usage: just bench-eval [runs]
bench-eval runs="5":
    bash "{{repo_root}}/scripts/dev/eval-bench.sh" --runs {{ runs }}

# --- Live Coding --------------------------------------------------

# Run the Renoise tracker under pw-jack (JACK driver into the shared graph)
renoise:
    @$HOME/.local/bin/renoise-pwj

# Send OSC to Renoise's built-in OSC server (help lists all commands)
renoise-osc args="":
    @renoise-osc {{ args }}

# Record the Renoise audio (game-stereo sink by default; see renoise-osc help record)
renoise-record args="":
    @renoise-record {{ args }}

# --- On-demand apps ---------------------------------------------------------------

# List the on-demand GC roots and the store paths they pin
apps:
    @nix-apps list

# Compare every root with the current flake (current/stale/external)
apps-status:
    @nix-apps status

# Rebuild roots from the current flake (all managed, or the names given)
apps-update *names:
    @nix-apps update {{ names }}

# --- Keyboard (QMK) ---------------------------------------------------------------

# Build and flash the Wellum keymap onto both Ferris Sweep halves (RP2040)
wellum:
    bash "{{repo_root}}/scripts/dev/qmk-wellum.sh" flash

# Build the Wellum keymap for the Ferris Sweep without flashing
wellum-build:
    bash "{{repo_root}}/scripts/dev/qmk-wellum.sh" build

# Build and flash the Wellum keymap onto an AVR Pro Micro/Elite-C Sweep
wellum-avr:
    WELLUM_CONVERT= bash "{{repo_root}}/scripts/dev/qmk-wellum.sh" flash

# --- Steam 32-bit graphics --------------------------------------------------------

# Build and pin the out-of-closure 32-bit Mesa that Steam launch options use for
# 32-bit games (the system ships no 32-bit graphics drivers on purpose; see
# modules/user/games/launchers.nix). Writes the GC root at
# ~/.local/state/rct32-mesa — re-run only after the root is gone or to refresh
# drivers on a nixpkgs bump.
rct32-mesa:
    nix build nixpkgs#pkgsi686Linux.mesa --out-link ~/.local/state/rct32-mesa

# Reproducible RCT Classic setup: 32-bit Mesa GC root + Steam launch options.
# Steam must be closed; see scripts/dev/steam-rct32.sh.
rct32-setup:
    bash "{{repo_root}}/scripts/dev/steam-rct32.sh"
