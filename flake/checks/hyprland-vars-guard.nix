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
mkScriptCheck "hyprland-vars" [ pkgs.gnugrep ] ''
  mkdir -p "$TMPDIR/repo/files/gui"
  cp -r ${../../files/gui/hypr} "$TMPDIR/repo/files/gui/hypr"
  bash ${../../scripts/dev}/check-hyprland-vars.sh "$TMPDIR/repo"
''
