{
  pkgs,
  mkScriptCheck,
  ...
}:
mkScriptCheck "build-toplevel-self-test" [ pkgs.jq ] ''
  bash ${../../tooling/scripts}/tests/build-toplevel.test.sh
''
