# Hosts

Machine-specific configurations.

## Available Hosts

| Host      | Description         |
| --------- | ------------------- |
| `trantor` | Primary workstation |

## Structure

Each host directory contains:

- `default.nix` — Entry point
- `hardware.nix` — Hardware configuration
- `networking.nix` — Network settings
- `services/` — Host-specific services (`policy.nix`, `vpn.nix`, `telegram-units.nix`)

## Adding a Host

1. Create `hosts/new-host/default.nix`
1. Register it in `flake/nixos.nix`: add `"new-host" = mkHost "new-host";` to the output set
1. Build and activate as the invoking user, with root used only for profile/activation:
   `just switch-sudo new-host`
