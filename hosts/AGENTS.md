# AGENTS usage for hosts/

Scope

- Applies to `hosts/` (machine-specific NixOS configs).
- Repo-wide rules from `/etc/nixos/AGENTS.md` remain in effect.

Guidelines

- Keep changes isolated to the relevant host directory; share logic via modules/profiles instead of
  copy-pasting between hosts.
- Host-wide eval facts (`locale`, `timeZone`, `excludedDomains`, `riskyPaths`) live in
  `hosts/<host>/host.nix`, read by `flake/nixos.nix` and excluded from module auto-import.
- Match the existing split (`hardware.nix`/`hardware/`, `networking.nix`, `services/`,
  `filesystems.nix`, `notify-*.nix`/`notify/` + `telegram.nix`, `unbound-hosts.nix`) and keep host
  glue light.
- Do not embed secrets; pull them from `secrets/` or options.
- Use feature toggles in `modules/features/` (or host profiles) rather than ad-hoc host hacks
  whenever possible.
