# Kernel configuration: the modules in this directory (params, sysctl,
# localmodconfig, overlay.config H19/H20 trims) and the profiles.* toggles they
# derive from. PREEMPT_RT, the pinned 7.3.1 source and the ZFS 7.3 backports are
# documented in params.nix and localmodconfig.nix.

{ neg, ... }:
{
  imports = neg.importDir { dir = ./.; };
}
