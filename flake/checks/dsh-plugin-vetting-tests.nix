{ pkgs, ... }:
# Runs the vendored dsh-plugin-vetting unit tests (plugin_vet lossless JSON and
# output.schema contract, roster discovery, gate=off non-invasiveness) so a
# regression cannot reach the profile before `just check` catches it.
pkgs.runCommand "check-dsh-plugin-vetting-tests"
  {
    nativeBuildInputs = [ pkgs.nodejs ];
  }
  ''
    node --test ${../../modules/user/nix-maid/apps/dsh-plugin-vetting}/test/scan.test.mjs > tap.log 2>&1 || {
      cat tap.log >&2
      exit 1
    }
    echo "check: dsh-plugin-vetting unit tests OK"
    touch $out
  ''
