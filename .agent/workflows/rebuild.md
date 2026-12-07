______________________________________________________________________

## description: Rebuild NixOS configuration

# Rebuild NixOS

## Quick Command

```bash
just switch-sudo
```

`just deploy` and `just agent-switch` currently fail: `features.security.agentSwitch` and
`features.system.rolloutWatch` are off on trantor, so the root unit they start does not exist. See
"Who runs it" for how to bring the mechanism back.

`deploy` builds the host toplevel through rom (the build-graph monitor), updates
`/nix/var/nix/profiles/system` and runs `switch-to-configuration switch` — the same steps as
`nixos-rebuild switch`, with the build rendered as a graph.

Nothing deploys a commit on its own any more: the watcher is off (see "Automatic rollout"), so every
generation comes from `just switch-sudo`, which prompts for the password.

## Steps

1. **Check configuration**:

   ```bash
   just check
   ```

1. **Build without switching**:

   ```bash
   rom build .#nixosConfigurations.trantor.config.system.build.toplevel \
     -- --out-link result
   ```

1. **Switch to new generation**: with the mechanism off, the artifact is only a build; the switch
   itself is the password-gated recipe:

   ```bash
   just switch-sudo
   ```

   (`just agent-switch "$(readlink -f result)"` is the passwordless path and works only while
   `features.security.agentSwitch` is on.)

## Options

| Flag             | Description        |
| ---------------- | ------------------ |
| `--flake .#host` | Use flake for host |
| `--show-trace`   | Show error trace   |
| `--dry-run`      | Preview changes    |

`--upgrade` is deliberately absent: it moves flake inputs, and this flake declares none — pins move
through `tack update` (see `just update` and `.tack/pins.toml`).

## Troubleshooting

If build fails:

```bash
just lint      # Check for errors
just check     # Run all checks
```

## Non-interactive runs (agents, CI)

On this host do not call `sudo nixos-rebuild switch`: the build runs as root, which cannot fetch the
private `aurora` `git+ssh` pin (see "Human switch" below). `just agent-switch` is the
non-interactive path: it builds as the invoking user and activates through polkit, no password.
`just switch-sudo` builds the same way but activates through sudo, so it is human-only.

The stdin caveat still matters where `nixos-rebuild` is usable at all. It re-execs itself through
`systemd-run --pipe`, which forwards its own stdin into the transient unit. When the caller's stdin
is a **socket** (an agent's tool shell, some CI runners) systemd refuses it:

```
Failed to start transient service unit: StandardInputFileDescriptor passed is of
incompatible type: Protocol wrong type for socket
```

The build succeeds and nothing is applied, so redirect stdin from `/dev/null`:

```bash
sudo nixos-rebuild switch --flake .#trantor < /dev/null
```

That redirect does not help on trantor: the private input fails first. Use the recipes.

## Who runs it

Two paths. The agent rollout is **off on trantor today** (`hosts/trantor/default.nix` sets
`features.security.agentSwitch.enable = false` and `features.system.rolloutWatch.enable = false`):
the units below are not installed, so an agent asks the human to run `just switch-sudo`. Flipping
both flags back on restores it.

1. **Agent rollout (no password), when enabled.** `features.security.agentSwitch` installs a
   root-owned oneshot unit plus a polkit rule that lets the main user start exactly
   `nixos-agent-rollout.service` (`modules/security/agent-switch.nix`) — polkit, not setuid sudo, so
   the trigger also works from a session sandbox. The unit re-builds the flake as the main user
   (root's libgit2 refuses a user-owned repository) and activates the verified store path as root;
   it **refuses** when the tree no longer builds the toplevel named in
   `/etc/nixos/.agent/switch-request`, and removes the request on success:

   ```bash
   cd /etc/nixos
   just fmt && just lint
   rom build .#nixosConfigurations.trantor.config.system.build.toplevel \
     -- --out-link result
   just agent-switch "$(readlink -f result)"   # request + start unit + tail the journal
   ```

   The run lands in the journal: HEAD, the dirty-file list (the tree *is* what gets activated), the
   artifact and the activation output — `journalctl -u nixos-agent-rollout`.

   The unit file is a constant string: it must never contain a store path, otherwise a switch that
   rebuilds one of those paths would stop the unit that is running the switch (2026-10-17: an
   activation died on `status=15/TERM` this way). The worker binary keeps the `nixos-agent-switch`
   name, and a pre-rename generation still ships `nixos-agent-switch.service`; the recipes fall back
   to that unit name.

1. **Human switch — the only path today.** Use it when the mechanism is off, not activated yet, or
   when the change *is* the mechanism:

   ```bash
   just switch-sudo
   ```

   The recipe builds with the invoking user's credentials, then hands the profile and the activation
   to root through sudo: `nix-env --set` on `/nix/var/nix/profiles/system` plus
   `switch-to-configuration` with `NIXOS_INSTALL_BOOTLOADER=1`, password prompt included. That is
   the point of a fallback — it needs neither the polkit rule nor a working
   `nixos-agent-rollout.service`. A root-side *build* is still not possible: `aurora` is a private
   `git+ssh` pin and root has no access to it, while the fetcher clones a git pin on every
   evaluation (root's per-user fetcher cache stays empty even after the user built the same tree).
   `sudo nixos-rebuild switch` therefore stops at
   `error: Failed to fetch git repository 'ssh://git@github.com/neg-serg/aurora'` — measured
   2026-11-26 17:15:48, twelve seconds in, and the same failure hit the agent unit on 2026-11-25.
   `just deploy` stays on the polkit path: build, then `just agent-switch`.

`sudo` is password-gated, and now genuinely so: the `nixos-rebuild` and `env *` NOPASSWD entries
were removed on purpose (`modules/security/default.nix` — passwordless arbitrary root, since the
activated flake is user-writable), `security.pam.sshAgentAuth` is off (the login key has no
passphrase and is no longer loaded into the agent, so `sudo -n` cannot authenticate itself), and
`features.security.tpmSudo` is off on this host. With the agent-switch mechanism off there is **no**
passwordless root path left. Never add `-n` to a sudo command.

## Automatic rollout (watcher)

**Currently disabled** together with `features.security.agentSwitch`; enabling it means flipping
both flags and switching once by hand. When enabled it runs `nixos-rollout-watch` every two minutes
in the user manager (`modules/user/nix-maid/sys/user-services/rollout-watch.nix`). For a new commit
on a clean `main` it runs `just check-fast`, builds the host toplevel and writes the verified store
path to `.agent/switch-request` — the same request an agent makes by hand above — then starts
`nixos-agent-rollout` itself and waits for the result. The report goes to ntfy, the desktop and
Telegram.

Changes under `secrets/`, `modules/system/net/vpn/`, `modules/security/`, the watcher itself and
`.tack/` are **not** deployed automatically: the report asks for `just switch-sudo` instead, because
a wrong secret/VPN/security-module change can lock the host out, and the pin lock is the only gate
on external sources that no signature check covers.

- state (`head`, `status`, `base`, the last `check.log`/`build.log`):
  `~/.local/state/nixos-rollout-watch/`
- journal: `journalctl --user -u nixos-rollout-watch`
- pause: `systemctl --user stop nixos-rollout-watch.timer`
- a manual switch, an agent rollout or a rollback between two ticks rebases the watcher on HEAD and
  sends nothing — it never deploys over a deliberate human action.
