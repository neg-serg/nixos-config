# pleamar-config (external flake) host glue.
#
# The shell itself — scenes, worker crates, nix-maid units and the login layer —
# lives in github:neg-serg/pleamar-config and is imported in flake/nixos.nix.
# This file only tells it what the host decided: whether the feature flag is on,
# and which checkout the deployed scene links should point at.
#
# `liveRoot` must be the checkout the pin is taken from
# (`git+file:///home/neg/.local/src/nix/pleamar-config` in `.tack/pins.toml`): the module
# links ~/.config/pleamar/{shells,lib,themes} straight at that directory, so
# scene edits apply without a rebuild. The pin type only decides how the module
# and worker sources are locked, not where the scenes are read from.
{ config, ... }:
{
  pleamar-config.enable = config.lib.neg.enabled "gui.pleamar";
  pleamar-config.liveRoot = "${config.lib.neg.homeDir}/.local/src/nix/pleamar-config";
}
