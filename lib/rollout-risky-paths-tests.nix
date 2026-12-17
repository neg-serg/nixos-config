# Pure assertions over features.system.rolloutWatch.riskyPaths.
#
# The watcher runs `just check-fast` from the commit it is about to deploy, so
# the gate's own definitions are part of the trust boundary: a commit that
# weakens a check must stop for a manual switch like any other risky path.
{ lib }:
let
  t = import ./test-suite.nix;
  inherit (t) check;

  requiredPrefixes = [
    "flake/checks/"
    "flake/parts/30-checks.nix"
    "tooling/checks/"
    "tooling/scripts/lint.sh"
    ".githooks/"
  ];

  covered = risky: path: builtins.any (prefix: lib.hasPrefix prefix path) risky;
in
{
  inherit requiredPrefixes;

  forHosts =
    hosts:
    t.suite (
      lib.concatLists (
        lib.mapAttrsToList (
          name: risky:
          map (
            p: check (covered risky p) "host ${name}: riskyPaths does not cover gate path ${p}"
          ) requiredPrefixes
        ) hosts
      )
    );
}
