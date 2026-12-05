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
# A changed all-maid has one switch trigger. The upstream system unit remains
# enabled for boot, while the user unit keeps its normal restart triggers.

let
  trantor = self.nixosConfigurations.trantor.config;
  systemUnit = trantor.systemd.services.maid-system-activation;
  userUnit = trantor.systemd.user.services.maid-activation;
  valid =
    !systemUnit.restartIfChanged
    && systemUnit.enable
    && builtins.elem "multi-user.target" systemUnit.wantedBy
    && !(trantor.system.activationScripts ? maidForceRestart)
    && userUnit.restartIfChanged
    && userUnit.restartTriggers != [ ];
in
if valid then
  pkgs.runCommand "check-maid-activation-single-trigger" { } ''
    echo "maid activation: user restartTriggers and enabled multi-user boot safety net present"
    touch $out
  ''
else
  throw "maid-activation needs user restartTriggers and an enabled boot-only system safety net"
