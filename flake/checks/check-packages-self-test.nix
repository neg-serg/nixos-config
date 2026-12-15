{
  pkgs,
  mkScriptCheck,
  ...
}:
mkScriptCheck "check-packages-self-test" [ pkgs.gawk pkgs.gnugrep pkgs.jq ] ''
  bash ${../../tooling/scripts}/tests/check-packages.test.sh
''
