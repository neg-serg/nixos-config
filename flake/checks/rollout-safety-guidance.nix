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
mkScriptCheck "rollout-safety-guidance" [ pkgs.gnugrep ] ''
  if grep -Fq 'sudo nixos-rebuild' \
    ${../../modules/user/nix-maid/sys/user-services/rollout-watch.nix} \
    ${../../hosts/README.md}; then
    echo "unsafe nixos-rebuild instruction found" >&2
    exit 1
  fi
  grep -Fq 'switch-to-configuration switch' ${../../modules/user/nix-maid/sys/user-services/rollout-watch.nix}
  grep -Fq 'just switch-sudo new-host' ${../../hosts/README.md}
''
