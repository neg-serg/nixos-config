{
  description = "Neg-Serg configuration";
  # `pipe-operators` is not optional here: lib/neg-helpers.nix,
  # modules/nix/default.nix and hosts/trantor/networking.nix use `|>`. The
  # activated system also sets it in nix.settings.experimental-features; this
  # entry covers evaluation before that config exists (fresh checkout,
  # `nix flake check` on another machine). accept-flake-config is off
  # system-wide, so nix asks once per command before applying it; answering no
  # still evaluates on this host, since the system already has the feature.
  nixConfig = {
    extra-experimental-features = "pipe-operators";
  };

  # No `inputs` block: the 44 pins live in .tack/pins.toml, are locked by
  # .tack/pins.lock.json, and arrive here already evaluated by
  # .tack/default.nix. `self` is threaded in by hand because flake-parts takes
  # it from `inputs.self`. `tackOverrides` is empty unless this flake is
  # consumed by another tack project.
  outputs =
    { self, ... }@args:
    let
      pins = (import ./.tack) { overrides = args.tackOverrides or { }; };
      inputs = pins // { inherit self; };
    in
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" ];
      imports = [ (inputs.import-tree ./flake/parts) ];
    };
}
