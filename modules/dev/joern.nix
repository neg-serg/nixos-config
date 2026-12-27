# Joern code analysis platform (features.dev.joern) from github.com/joernio/joern.
# Only launchers enter system-path: the first call builds `.#joern` and pins it
# at ~/.local/state/nix-apps/joern, keeping the ~2.9 GiB JVM stack out of the
# system closure.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  enabled = config.lib.neg.enabled "dev.joern";
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  config = lib.mkIf enabled {
    environment.systemPackages = [
      (onDemand {
        name = "joern";
        attr = "joern";
        aliases = [
          "joern-parse" # build a code property graph from source
          "joern-export" # export a CPG to external graph formats
          "joern-scan" # run static analysis queries on code
          "joern-flow" # query data flows between source and sink
          "joern-slice" # slice a program around a target
          "joern-vectors" # compute code embeddings
        ];
      }) # Joern CLI and its companion tools, built on first use
    ];
  };
}
