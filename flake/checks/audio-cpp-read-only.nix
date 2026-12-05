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
# Read-only model queries must not create their target directory.
mkScriptCheck "audio-cpp-read-only" [ ] ''
  work="$TMPDIR/audio-cpp-read-only"
  mkdir -p "$work"
  set +e
  bash ${../../scripts/dev}/audio-cpp-models.sh --check --dir "$work/missing"
  check_rc=$?
  set -e
  [ "$check_rc" -eq 1 ]
  [ ! -e "$work/missing" ]
  bash ${../../scripts/dev}/audio-cpp-models.sh --dry-run --dir "$work/dry-missing"
  [ ! -e "$work/dry-missing" ]
''
