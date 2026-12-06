#!/usr/bin/env bash
# Keep the trantor-only memo out of direct builds for every other host.
set -euo pipefail

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPTS_DIR=$(dirname "$TESTS_DIR")
TMP=$(mktemp -d "${TMPDIR:-/tmp}/build-toplevel.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT
REPO="$TMP/repo"
mkdir -p "$REPO/tooling/scripts" "$TMP/bin" "$TMP/toplevel"
cp "${BUILD_TOPLEVEL_SOURCE:-$SCRIPTS_DIR/build-toplevel.sh}" "$REPO/tooling/scripts/build-toplevel.sh"

printf '#!%s\n' "$BASH" > "$TMP/bin/rom"
cat >> "$TMP/bin/rom" << 'EOF'
set -euo pipefail
printf '%s\n' "$*" >> "$ROM_LOG"
ln -s "$FAKE_TOPLEVEL" result
EOF

cat > "$REPO/tooling/scripts/nixos-eval-gate.sh" << 'EOF'
set -euo pipefail
printf 'called\n' >> "$GATE_LOG"
printf '{"drvPath":"/nix/store/test.drv","toplevel":"%s"}\n' "$FAKE_TOPLEVEL"
EOF
chmod +x "$TMP/bin/rom" "$REPO/tooling/scripts/nixos-eval-gate.sh"
export PATH="$TMP/bin:$PATH"
export ROM_LOG="$TMP/rom.log"
export GATE_LOG="$TMP/gate.log"
export FAKE_TOPLEVEL="$TMP/toplevel"

cd "$REPO"
output=$(bash tooling/scripts/build-toplevel.sh "$REPO" trantor)
[ "$output" = "$FAKE_TOPLEVEL" ]
grep -F 'build /nix/store/test.drv^*' "$ROM_LOG" > /dev/null
[ "$(wc -l < "$GATE_LOG")" -eq 1 ]
echo 'trantor: canonical gate and derivation build used'

rm result
new_output=$(bash tooling/scripts/build-toplevel.sh "$REPO" new-host --verbose)
[ "$new_output" = "$FAKE_TOPLEVEL" ]
[ "$(wc -l < "$GATE_LOG")" -eq 1 ]
grep -F 'build .#nixosConfigurations.new-host.config.system.build.toplevel' "$ROM_LOG" > /dev/null
grep -F -- '-L -v' "$ROM_LOG" > /dev/null
echo 'new-host: direct host attr used without the trantor gate; verbose flags preserved'
