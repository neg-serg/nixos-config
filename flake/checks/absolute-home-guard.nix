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
# Same class, the other absolute: `$HOME`-relative paths written as
# /home/<user> instead of config.lib.neg.homeDir (modules, hosts, lib).
mkScriptCheck "absolute-home" [ pkgs.findutils pkgs.gawk ] ''
  test -f ${textCheckSource}/modules/user/nix-maid/hyprland/main.nix
  test -f ${textCheckSource}/hosts/trantor/default.nix
  test -f ${textCheckSource}/lib/on-demand-app.nix
  bash ${../../scripts/dev}/check-absolute-home.sh ${textCheckSource}

  fixture="$TMPDIR/absolute-home-negative"
  mkdir -p "$fixture"/{modules,hosts,lib}
  printf '{ }\n' > "$fixture/hosts/ok.nix"
  printf '{ }\n' > "$fixture/lib/ok.nix"
  printf 'home = "/home/alice/file";\n' > "$fixture/modules/bad.nix"
  if bash ${../../scripts/dev}/check-absolute-home.sh "$fixture" > "$TMPDIR/absolute-home-negative.log" 2>&1; then
    echo "absolute-home negative control was not rejected" >&2
    exit 1
  fi
  grep -F "modules/bad.nix" "$TMPDIR/absolute-home-negative.log" > /dev/null
  echo "absolute-home negative control: rejected"
''
