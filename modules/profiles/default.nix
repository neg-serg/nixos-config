#
# Profiles and feature flags
# (keep this header in sync with the code it describes)
#

# - Bundle profiles: `features.profiles` lists bundle names; each name imports
#   `modules/profiles/<name>.nix`, which sets flag defaults with `mkDefault`.
#   The list is an unordered set: overlapping flags must agree or eval conflicts
#   with a multiple-definition error. Profiles: `desktop`, `gaming`, `dev`.

# - Option profiles: a separate mechanism. `profiles.<name>.enable` gates
#   kernel/performance/security settings; the files live next to what they
#   configure (debug, performance, security, vm, work here, `games` in
#   `modules/user/games/`, `network` in `modules/system/net/`).

# - Service profiles: `servicesProfiles.<name>.enable`, declared in
#   `modules/profiles/services.nix` (the former `profiles.services.*` alias was
#   removed as dead code, audit 2026-09-15 — nothing ever set it).

# - Host-specific config belongs in `hosts/<host>/*.nix` (NIC names, local DNS
#   rewrites); hosts set desired values directly, no mkForce needed.

{ neg, ... }:
{
  # `features.profiles` is declared in modules/features/profiles.nix: every
  # `features.*` option has one home, and the profiles domain only reads it.
  # All profile files are imported unconditionally; each one gates itself on the
  # membership of its name in that list (Nix is lazy — only a passing mkIf runs).
  imports = neg.importDir { dir = ./.; };
}
