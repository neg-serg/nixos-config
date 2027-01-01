# notify-netops.nix — operational notifier for host "trantor".
#
# ntfy-system-stale (oneshot + timer, weekly Monday 10:00): reminds to run
#     `just update` when the last commit that touched .tack/pins.lock.json is
#     older than 14 days. Posts an info/low ntfy message to the local server topic
#     `system`. Gated on features.net.netHealth and features.net.ntfy (the
#     latter starts the local server on :2586).
{
  config,
  lib,
  pkgs,
  neg,
  ...
}:
let
  inherit (lib) mkIf mkMerge;

  systemdUser = neg.systemdUser lib;

  # Weekly "pins are stale" reminder on the local ntfy server.
  staleScript = pkgs.writeShellApplication {
    name = "ntfy-system-stale";
    runtimeInputs = [
      pkgs.curl # ntfy POST
      pkgs.coreutils # date arithmetic
      pkgs.git # read last .tack-touching commit date
    ];
    text = builtins.readFile (
      pkgs.replaceVars ./notify/netops-stale.sh {
        curl = pkgs.curl;
      }
    );
  };
in
mkMerge [
  # ntfy-system-stale (gated on the net-health feature flag plus
  # features.net.ntfy, which supplies the local ntfy server on :2586)
  (mkIf ((config.lib.neg.enabled "net.netHealth") && (config.lib.neg.enabled "net.ntfy")) (
    systemdUser.mkTimer {
      name = "ntfy-system-stale";
      description = "Remind to run just update when the tack pins are stale";
      timerDescription = "Weekly stale-pins reminder";
      script = lib.getExe staleScript;
      onCalendar = "Mon *-*-* 10:00:00";
    }
  ))
]
