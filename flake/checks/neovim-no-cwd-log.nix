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
# Neovim must not fall back to ./nvim.log when the state log is inaccessible.
# Use the configured log destination and a read-only state file to reproduce
# the DSH sandbox condition without depending on the host's home directory.

let
  trantor = self.nixosConfigurations.trantor.config;
  nvim = lib.findFirst (
    p: (p.pname or "") == "neovim"
  ) (throw "Neovim is missing from trantor") trantor.environment.systemPackages;
in
mkScriptCheck "neovim-no-cwd-log" [ nvim ] ''
  set -eu
  export HOME="$TMPDIR/home"
  export XDG_RUNTIME_DIR="$TMPDIR/runtime"
  export XDG_STATE_HOME="$TMPDIR/state"
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME/nvim/logs"
  chmod 700 "$XDG_RUNTIME_DIR"
  state_log="$XDG_STATE_HOME/nvim/logs/nvim.log"
  : > "$state_log"
  chmod 444 "$state_log"
  cd "$TMPDIR"
  env -u NVIM_LOG_FILE nvim --clean --headless '+qa'
  test ! -e "$TMPDIR/nvim.log"
''
