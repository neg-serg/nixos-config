# Feature dependency data and the effective-flag resolver consumed by
# config.lib.neg.enabled (modules/core/neg.nix). Ancestors that declare
# `.enable` are enforced by path walk; only cross-namespace requirements and
# explicit blockers live here.
{ lib }:
let
  requires = {
    # The watcher's root unit belongs to agent-switch; without it every tick
    # would start nothing.
    "system.rolloutWatch" = [ "security.agentSwitch" ];
  };

  # dev-speed mode trims these regardless of raw flag values.
  blockedBy = {
    "web.tools" = [ "devSpeed" ];
    "gui.qt" = [ "devSpeed" ];
    "gui.pleamar" = [ "devSpeed" ];
    "fun" = [ "devSpeed" ];
    "dev.ai" = [ "devSpeed" ];
    "torrent" = [ "devSpeed" ];
  };

  flag =
    features: p:
    let
      value = lib.attrByPath (lib.splitString "." p) null features;
    in
    if builtins.isAttrs value && value ? enable && builtins.isBool value.enable then
      value.enable
    else
      null;

  enabled =
    features: path:
    let
      parts = lib.splitString "." path;
      ancestors = lib.filter (p: flag features p != null) (
        map (len: lib.concatStringsSep "." (lib.take len parts)) (lib.range 1 (builtins.length parts - 1))
      );
      needs = requires.${path} or [ ];
      blockers = blockedBy.${path} or [ ];
    in
    flag features path == true
    && builtins.all (p: enabled features p) ancestors
    && builtins.all (p: enabled features p) needs
    && !(builtins.any (p: enabled features p) blockers);
in
{
  inherit
    requires
    blockedBy
    enabled
    ;
}
