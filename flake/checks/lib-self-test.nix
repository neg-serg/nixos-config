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
# ── lib.sh self-test ───────────────────────────────────────────────
# scripts/dev/lib.sh is sourced by every lint gate and by the checks below;
# scripts/dev/lib.test.sh pins its parallel, path and Python-venv helpers.
# A broken helper fails `just check` instead of surfacing as a mysterious
# lint failure later.

mkScriptCheck "lib-self-test" [ ] ''
  # Splice the whole scripts/dev dir so the test finds lib.sh next to itself.
  bash ${../../scripts/dev}/lib.test.sh
''
