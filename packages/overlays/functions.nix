{ inputs, paths }:
_final: prev: {
  # Shared helper functions under pkgs.neg.functions to DRY up overlay patterns.
  # neg sub-attributes are merged once in packages/overlay.nix — no
  # `(prev.neg or {})` accumulation here (prev is the unmodified base).
  neg = {
    functions = {
      # callPkg: callPackage with automatic `inputs` injection for packages
      # that declare an `inputs` argument (sniffed via functionArgs). Single
      # source of truth — tools.nix / gui.nix alias it instead of redefining.
      callPkg =
        path: extraArgs:
        let
          f = import path;
          formals = builtins.functionArgs f;
          # Same sniffing as `inputs`: a package declares what it wants, the
          # helper fills it in, so no call site grows a path argument by hand.
          autoArgs =
            (if builtins.hasAttr "inputs" formals then { inherit inputs; } else { })
            // (if builtins.hasAttr "paths" formals then { inherit paths; } else { });
        in
        prev.callPackage path (autoArgs // extraArgs);

      # The repo-root resolver, for overlays/packages that want it without
      # declaring a formal (pkgs.neg.functions.paths).
      inherit paths;

      # mkScQuark / mkScPlugin and the SuperCollider packages themselves moved
      # to github:neg-serg/nixos-music (inputs.nixos-music); they are reached
      # as pkgs.music.* there, not through pkgs.neg.

      # mkCraftApp: the builder for the three ArtCraft apps that nixpkgs has no
      # recipe for (figcraft, solidcraft, craft-anything — they live in
      # github:neg-serg/nixos-pkgs and call `neg.functions.mkCraftApp`). This
      # overlay's `functions` is the one the host's package set ends up with, so
      # the builder is re-exported from the input's lib instead of a second copy
      # in packages/lib/.
      mkCraftApp = prev.callPackage (inputs.neg-pkgs + "/lib/mkCraftApp.nix") { };
    };
  };
}
