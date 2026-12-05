# Shared constructors for the per-check files in this directory.
#
# One check per file: the file name is the `checks.<system>` attribute name,
# `default.nix` is the aggregator and this file is the only non-check module
# here. `mkStubArgs` comes from flake/nixos.nix mkSpecialArgs, the same function
# the real hosts use.
{
  pkgs,
  nixpkgs,
  mkSpecialArgs,
}:
let
  inherit (nixpkgs) lib;

  # Module arguments for the evalModules-based checks, built by the same
  # function the real hosts use (flake/nixos.nix mkSpecialArgs). The previous
  # hand-kept copy had drifted: no `opts` and a raw `self` as `filteredSource`.
  # `pkgs` is added here because lib.evalModules, unlike
  # lib.nixosSystem, does not inject it.
  mkStubArgs =
    domainFilter:
    mkSpecialArgs
    // {
      inherit domainFilter pkgs;
    };

  # Eval-only unit checks (lib/*-tests.nix) return { failures, checks, report }.
  # A clean run becomes a trivial runCommand; a failure aborts evaluation.
  mkOkCheck =
    name: t:
    if t.failures == [ ] then
      pkgs.runCommand "check-${name}" { } ''
        echo "check: ${name} OK (${toString (builtins.length t.checks)} assertions)"
        touch $out
      ''
    else
      builtins.throw "${name} check failures: ${t.report}";

  # Shared shape of the script gates below: bash and coreutils are always in
  # the environment, `deps` adds what the script itself shells out to, and the
  # caller splices the script body (it still owns any tree copies it needs).
  mkScriptCheck =
    name: deps: script:
    pkgs.runCommand "check-${name}"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.coreutils
        ]
        ++ deps;
      }
      ''
        ${script}
        touch $out
      '';

  # Both read-only text guards scan the same immutable snapshot. Keeping real
  # directories (rather than symlinks that find would skip) preserves scanning
  # without copying these trees into each check's TMPDIR.
  textCheckSource =
    let
      rootPrefix = (toString ../../.) + "/";
    in
    builtins.path {
      name = "neg-text-check-source";
      path = ../../.;
      filter =
        path: _type:
        let
          relative = lib.removePrefix rootPrefix (toString path);
        in
        lib.any (dir: relative == dir || lib.hasPrefix (dir + "/") relative) [
          "modules"
          "hosts"
          "overlays"
          "lib"
        ];
    };

in
{
  inherit
    mkStubArgs
    mkOkCheck
    mkScriptCheck
    textCheckSource
    ;
}
