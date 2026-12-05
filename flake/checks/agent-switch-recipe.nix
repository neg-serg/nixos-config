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
# ── agent-switch recipe contract ───────────────────────────────────
# The manual recipe must not report launcher success when the worker refused,
# failed, or never verified the requested current-system. It must also stop
# before starting the launcher when the switch request cannot be written.
# The fixture extracts the real recipe and stubs systemctl; no unit is started.

mkScriptCheck "agent-switch-recipe"
  [
    pkgs.just
    pkgs.gnused
    pkgs.gawk
  ]
  ''
    bash ${../../scripts/dev}/check-agent-switch-recipe.sh ${../../Justfile}
  ''
