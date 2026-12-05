{
  pkgs,
  pluginsFile,
}:
let
  protocol = import ./plugin-load.nix {
    attempts = 2;
    delay = "0";
  } "^Plugin demo ";

  fakeHyprctl = pkgs.writeShellScriptBin "hyprctl" ''
    count_file="''${FAKE_HYPRCTL_COUNT:?}"
    count=$(cat "$count_file" 2> /dev/null || printf '0')
    count=$((count + 1))
    printf '%s\n' "$count" > "$count_file"
    if [ "$1" = plugin ] && [ "$2" = list ]; then
      if [ "$count" -ge "''${FAKE_HYPRCTL_READY_AFTER:-2}" ]; then
        printf 'Plugin demo loaded\n'
      fi
    fi
  '';

  caseScript = pkgs.writeShellScript "plugin-load-case" ''
    set -eu
    hyprctl_bin=hyprctl
    plugin=/tmp/demo.so
    ${protocol.check}
    ${protocol.retry}
  '';
in
pkgs.runCommand "check-hyprland-plugin-retry"
  {
    nativeBuildInputs = [
      pkgs.bash # Execute the generated retry protocol
      pkgs.coreutils # Provide seq, sleep and test-file utilities
      pkgs.gnugrep # Match plugin-list output and pin caller integration
    ];
  }
  ''
    set -euo pipefail
    export PATH="${fakeHyprctl}/bin:$PATH"
    export FAKE_HYPRCTL_COUNT="$TMPDIR/count"
    printf '0\n' > "$FAKE_HYPRCTL_COUNT"
    export FAKE_HYPRCTL_READY_AFTER=2
    ${caseScript}
    test "$(cat "$FAKE_HYPRCTL_COUNT")" -gt 1

    # A never-ready endpoint must exhaust the same retry loop and fail.
    printf '0\n' > "$FAKE_HYPRCTL_COUNT"
    export FAKE_HYPRCTL_READY_AFTER=99
    set +e
    ${caseScript}
    rc=$?
    set -e
    test "$rc" -eq 1

    # The executable test covers the helper; these assertions pin all three
    # callers to that helper rather than another copied retry loop.
    for caller in hy3Load hymissionLoad hyprcaptureLoad; do
      grep -F "''${caller}.check" ${pluginsFile} > /dev/null
      grep -F "''${caller}.retry" ${pluginsFile} > /dev/null
    done
    echo "hyprland plugin retry: success-after-retry and timeout passed"
    touch $out
  ''
