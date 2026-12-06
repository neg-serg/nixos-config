{
  pkgs,
  mkScriptCheck,
  ...
}:
mkScriptCheck "build-toplevel-self-test" [ pkgs.jq ] ''
  bash ${../../scripts/dev}/build-toplevel.test.sh
''
