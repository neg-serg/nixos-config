{
  description = "Neg-Serg configuration";
  nixConfig = { extra-experimental-features = "pipe-operators"; };
  # No inputs block: the 43 pins live in .tack/pins.toml, are
  # locked by .tack/pins.lock.json and arrive here already evaluated by
  # .tack/default.nix, while self is threaded in by hand because flake-parts
  # takes it from inputs.self, and tackOverrides is empty unless this flake
  # is consumed by another tack project.
  outputs = { self, ... }@args:
    let pins = (import ./.tack) { overrides = args.tackOverrides or { }; }; inputs = pins // { inherit self; }; in
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
        systems = [ "x86_64-linux" ]; imports = [
            (inputs.import-tree ./flake/parts) ]; 
    };
}
