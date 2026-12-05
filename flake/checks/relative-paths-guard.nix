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
mkScriptCheck "relative-paths" [ pkgs.findutils pkgs.gawk ] ''
  test -f ${textCheckSource}/modules/user/nix-maid/hyprland/main.nix
  test -f ${textCheckSource}/hosts/trantor/default.nix
  test -f ${textCheckSource}/overlays/default.nix
  bash ${../../scripts/dev}/check-relative-paths.sh ${textCheckSource}

  # A planted violation must still fail; a silently empty scan cannot pass.
  fixture="$TMPDIR/relative-negative"
  mkdir -p "$fixture"/{modules,hosts,overlays}
  printf '{ }\n' > "$fixture/hosts/ok.nix"
  printf '{ }\n' > "$fixture/overlays/ok.nix"
  printf 'bad = ../../flake.nix;\n' > "$fixture/modules/bad.nix"
  if bash ${../../scripts/dev}/check-relative-paths.sh "$fixture" > "$TMPDIR/relative-negative.log" 2>&1; then
    echo "relative-paths negative control was not rejected" >&2
    exit 1
  fi
  grep -F "modules/bad.nix" "$TMPDIR/relative-negative.log" > /dev/null
  echo "relative-paths negative control: rejected"
''
