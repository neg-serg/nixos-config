______________________________________________________________________

## description: Update tack pins — all of them, one pin, or neg's own repositories

______________________________________________________________________

# Update Pins

Pins live in `.tack/pins.toml`; `tack update` rewrites `.tack/pins.lock.json`, and the flake reads
that lock through `.tack/default.nix`. `nix flake update`, `--override-input` and `flake.lock` no
longer take part.

## Update All Pins

```bash
just update      # tack update
tack look        # upstream drift only, writes nothing
```

Own repositories resolve through `git ls-remote` (they are `git+https` pins). The third-party pins
are `github:` and ask api.github.com; the `tack` wrapper in `overlays/tools.nix` exports the gh
token from the keyring, which keeps a full run inside the authenticated limit. `just update`, the
weekly `flake-bump-own` unit and a bare `tack` all go through it. Without gh, or with a locked
keyring, tack runs anonymously — 60 requests an hour — and prints `auth: https://api.github.com/...`
for the pins it could not lock: unlock the keyring, wait for the window and run `tack update <pin>`
for those names; the rest of the lock is already written.

## Unreachable Forge

tack resolves refs itself, has no `--proxy` flag, and reads only `HTTPS_PROXY`/`HTTP_PROXY`. A
`socks5h://` URL is rejected with `Could not initialize the http client`, so the Xray SOCKS5 inbound
that nix-daemon uses does not work here; only an HTTP CONNECT proxy does. `just update-proxy`
exports the sing-box mixed inbound (`http://127.0.0.1:10812`, override with `TACK_PROXY`) and runs
the same `tack update`.

```bash
just update-proxy                 # every pin, through the proxy
just update-proxy <pin>           # only the pins the direct run could not reach
```

A proxy fixes a forge this network cannot reach, nothing else: when the same URL answers HTTP 503
through the proxy too, the upstream is down. Leave the pin on its locked revision — a failed pin
keeps what the lock already had — and re-run later with `tack update <pin>`.

## Update One Pin

```bash
tack update nixpkgs
tack update aurora dsh-app     # several at once
```

A `?rev=` pin does not move until its hash is edited; `tack look` still reports the drift.

## Add Or Remove A Pin

```bash
tack add rust-overlay github:oxalica/rust-overlay   # writes [inputs.<name>] and locks it
tack rm rust-overlay                                # drops the block and its lock entry
```

`flake.nix` needs no edit: a pin arrives in `outputs` as `inputs.<name>` exactly like a flake input
did. After `tack add`, edit the new block for `follows` / `exclude_follow` / `type`; after changing
a `url` by hand, run `tack update <name>`. Delete the consumer (an `inputs.<name>` read, an overlay
entry) before removing a pin, or the next evaluation throws. `tack add` with a `github:` URL asks
api.github.com like any other `github:` pin, so add own repositories as `git+https://` (the URL
policy is at the top of `pins.toml`).

## Update Only My Pins

`just bump-own` bumps the pins that are neg's own repositories. Every published one is included,
aurora with a real build: a bump is kept only when the trantor toplevel still evaluates and, for
aurora, the player package still compiles; a failing bump is restored and listed. The result is one
`[flake] Bump own project inputs` commit, never pushed: review it and push by hand. Because the
commit changes `.tack/`, `rollout-watch` only reports it and stops; activate it manually with
`just switch-sudo`. The run always names what it deliberately left alone (`nix-optimized` unless
`--all`), so a green week cannot hide a stale pin.

```bash
just bump-own              # every published own pin; commit when eval/build passes
just bump-own --all        # also nix-optimized (PGO Nix; hours-long rebuild on the next switch)
just bump-own --no-commit  # leave .tack modified for review
```

The local `git+file:` pins stay manual: `pleamar-config` goes through `just pleamar-sync` (which
`just deploy` runs), and `emotion-diary` moves only when the served page should move.

The recipe refuses a dirty tree or a branch other than `main`, and never touches `nixpkgs` or
third-party pins.

On trantor `features.system.flakeBump.enable` runs the same script weekly (`flake-bump-own.timer`,
Sunday 04:00): the tick commits `.tack` and `rollout-watch` reports the commit, then stops for a
manual `just switch-sudo`. A dirty tree or another branch makes the tick skip quietly
(`--allow-skip`); a failed eval or a broken aurora build leaves the unit failed in
`systemctl --user --failed`. `features.system.flakeBump.heavy = true` adds `--all`, and
`features.system.flakeBump.calendar` moves the schedule.

## Pins That Need Their Own Steps

| Pin                                                                                                 | Why                                                                                                     |
| --------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `pleamar-config`                                                                                    | `git+file:` on `~/src/nix/pleamar-config`; `just pleamar-sync` re-resolves its committed HEAD           |
| `emotion-diary`                                                                                     | `git+file:`; the lock names the revision whose site is served                                           |
| `renoise-src`                                                                                       | `git+file:` on `~/src/nixos-src/renoise` with a `?rev=`; add the installers, commit, then edit the hash |
| `nixpkgs`, `nix-src`, `flake-parts`, `determinate`, `waylandar`, `multiverse`, `nix-cachyos-kernel` | `?rev=` pins; no automatic update                                                                       |
| `steam-config-nix`                                                                                  | tracks `feat/winetricks`, not a release                                                                 |

## Rebuild After Update

```bash
just switch-sudo
```

## Rollback

`tack undo` walks back the last pin edits (one step per run, `tack redo` reverses it). Its history
lives outside the repository, in the per-machine state directory, so it is not shared through git —
what git carries is `.tack/pins.lock.json`, so a rollback that must be reviewable is a revert.

If the switched system is broken:

1. **List generations**:

   ```bash
   sudo nix-env --list-generations --profile /nix/var/nix/profiles/system
   ```

1. **Switch to a previous generation**: replace `GENERATION` with its number from the list, select
   it, then activate that generation's own switch binary:

   ```bash
   sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation GENERATION
   sudo env NIXOS_INSTALL_BOOTLOADER=1 \
     /nix/var/nix/profiles/system/bin/switch-to-configuration switch
   ```

## Check Changelog

After updating nixpkgs:

```bash
dix /run/current-system result
```
