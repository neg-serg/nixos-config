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
  vars = self.nixosConfigurations.trantor.config.environment.variables;
  fzfOpts =
    map
      (name: {
        inherit name;
        value = vars.${name};
      })
      [
        "FZF_DEFAULT_OPTS"
        "FZF_CTRL_R_OPTS"
        "FZF_CTRL_T_OPTS"
      ];
in
pkgs.runCommand "check-fzf-opts"
  {
    nativeBuildInputs = [ pkgs.fzf ];
  }
  (
    lib.concatMapStrings (o: ''
      echo "check: fzf parses ${o.name}"
      opts="$(cat ${pkgs.writeText "fzf-${o.name}" o.value})"
      # 1) every option must be valid — an unknown/invalid option makes fzf exit != 0
      printf 'probe\n' | FZF_DEFAULT_OPTS="$opts" fzf --filter=probe >/dev/null
      # 2) a standalone '#' comment would silently eat the appended sentinel
      #    (exit 0) — a clean string must reject it (exit != 0)
      if printf 'probe\n' | FZF_DEFAULT_OPTS="$opts --no-such-fzf-sentinel-xyz" fzf --filter=probe >/dev/null 2>&1; then
        echo "FAIL: ${o.name} contains a standalone '#' comment — fzf silently dropped the rest of the options" >&2
        exit 1
      fi
      echo "check: fzf opts ${o.name} OK"
    '') fzfOpts
    + ''
      touch $out
    ''
  )
