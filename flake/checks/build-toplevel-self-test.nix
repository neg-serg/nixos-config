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
mkScriptCheck "build-toplevel-self-test" [ pkgs.jq ] ''
  bash ${../../scripts/dev}/build-toplevel.test.sh
''
