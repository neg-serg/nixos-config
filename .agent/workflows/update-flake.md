______________________________________________________________________

## description: Update flake inputs to latest versions

# Update Flake

## Update All Inputs

```bash
nix flake update
```

## Update Specific Input

```bash
nix flake lock --update-input nixpkgs
```

## Update Only My Inputs

`just bump-own` bumps just the inputs that are neg's own repositories. Each bump is kept only when
the trantor toplevel still evaluates; a failing bump is reverted and listed. The result is one
`[flake] Bump own project inputs` commit, never pushed: review it and push by hand. `rollout-watch`
deploys the commit on its next tick once the tree is clean.

```bash
just bump-own              # 19 light published inputs; commit when the eval passes
just bump-own --all        # also aurora and nix-optimized (long Rust/Vulkan/PGO rebuilds)
just bump-own --no-commit  # leave flake.lock modified for review
```

The local `git+file:` inputs `nixos-music` and `pleamar-config` stay manual: use their existing
commit/re-lock workflows rather than moving a local checkout behind the user's back.

The recipe refuses a dirty tree or a branch other than `main`, and never touches `nixpkgs` or
third-party pins.

On trantor `features.system.flakeBump.enable` runs the same script weekly (`flake-bump-own.timer`,
Sunday 04:00): the tick commits and `rollout-watch` deploys the commit. A dirty tree or another
branch makes the tick skip quietly (`--allow-skip`); a failed eval leaves the unit failed in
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

1. **Switch to previous**:

   ```bash
   sudo nixos-rebuild switch --rollback
   ```

## Check Changelog

After updating nixpkgs:

```bash
dix /run/current-system result
```
