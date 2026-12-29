# Browser Use CLI through nix-apps: only tiny launchers enter system-path; the
# first call builds `browser-use` (~500 MiB Python closure) and GC-roots it under
# ~/.local/state/nix-apps/browser-use. Refresh with `nix-apps update browser-use`.
{
  config,
  pkgs,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;
in
{
  environment.systemPackages = [
    (onDemand {
      name = "browser-use";
      attr = "browser-use";
      aliases = [ "browseruse" ];
    }) # Browser Use agent CLI; browser-use and browseruse share one root
  ];
}
