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
let
  gameGuard =
    self.nixosConfigurations.trantor.config.systemd.user.services.llama-swap-game-guard.serviceConfig.ExecStart;
in
mkScriptCheck "llama-game-guard" [ pkgs.procps pkgs.gnused ] ''
  bash ${../../scripts/dev}/llama-game-guard.test.sh ${pkgs.procps}/bin/pgrep ${gameGuard}
''
