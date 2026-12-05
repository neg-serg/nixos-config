{
  pkgs,
  lib,
  nixpkgs,
  inputs,
  self,
  mkOkCheck,
  mkScriptCheck,
  mkStubArgs,
  textCheckSource,
}:
# kitty configs: every map carries --allow-fallback=shifted,ascii (that is what
# serves the ru layout), action lines have no inline comments (kitty passes
# everything after the action to it as arguments) and stay ASCII-only.
mkOkCheck "kitty-config" (import ../../lib/kitty-config-tests.nix { lib = nixpkgs.lib; })
