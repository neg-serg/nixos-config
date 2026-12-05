______________________________________________________________________

## description: Update flake inputs to latest versions

# Update Flake

## Update All Inputs

```bash
just update
```

## Update Specific Input

```bash
nix flake lock --update-input nixpkgs
```

## Update Only My Inputs

`just bump-own` bumps the inputs that are neg's own repositories. Every published one is included,
aurora with a real build: a bump is kept only when the trantor toplevel still evaluates and, for
aurora, the player package still compiles; a failing bump is reverted and listed. The result is one
`[flake] Bump own project inputs` commit, never pushed: review it and push by hand. Because the
commit changes `flake.lock`, `rollout-watch` only reports it and stops; activate it manually with
`just switch-sudo`. The run always names what it deliberately left alone (`nix-optimized` unless
`--all`), so a green week cannot hide a stale pin.

```bash
just bump-own              # every published own input; commit when eval/build passes
just bump-own --all        # also nix-optimized (PGO Nix; hours-long rebuild on the next switch)
just bump-own --no-commit  # leave flake.lock modified for review
```

The local `git+file:` inputs `nixos-music` and `pleamar-config` stay manual: use their existing
commit/re-lock workflows rather than moving a local checkout behind the user's back.

The recipe refuses a dirty tree or a branch other than `main`, and never touches `nixpkgs` or
third-party pins.

On trantor `features.system.flakeBump.enable` runs the same script weekly (`flake-bump-own.timer`,
Sunday 04:00): the tick commits the lock and `rollout-watch` reports the commit, then stops for a
manual `just switch-sudo`. A dirty tree or another branch makes the tick skip quietly
(`--allow-skip`); a failed eval or a broken aurora build leaves the unit failed in
`systemctl --user --failed`. `features.system.flakeBump.heavy = true` adds `--all`, and
`features.system.flakeBump.calendar` moves the schedule.

## Common Inputs

| Input | Description | |-------|-------------| | `nixpkgs` | Main package repository | | `sops-nix`
| Secrets management |

## Rebuild After Update

```bash
just switch-sudo
```

## Rollback

If update breaks something:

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
