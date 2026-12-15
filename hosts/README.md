# Hosts

Machine-specific configurations.

## Available Hosts

| Host      | Description         |
| --------- | ------------------- |
| `trantor` | Primary workstation |

## Structure

Each host directory contains:

- `default.nix` — Entry point
- `host.nix` — Host descriptor read by `flake/nixos.nix` (`locale`, `timeZone`, `excludedDomains`,
  `riskyPaths`); excluded from module auto-import
- `hardware.nix` — Hardware configuration
- `networking.nix` — Network settings
- `services/` — Host-specific services (`policy.nix`, `vpn.nix`, `telegram-units.nix`)

## Adding a Host

1. Create `hosts/new-host/host.nix` with the host descriptor
1. Create `hosts/new-host/default.nix`
1. Hosts are discovered by the presence of `host.nix`, so no `flake/nixos.nix` edit is needed
1. Build and activate as the invoking user, with root used only for profile/activation:
   `just switch-sudo new-host`
