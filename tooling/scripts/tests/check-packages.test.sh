#!/usr/bin/env bash
# Hermetic regression for check-packages.sh: attribute discovery, default
# exclusion, named subset, failure propagation and dry-run forwarding.
set -uo pipefail

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPTS_DIR=$(dirname "$TESTS_DIR")
# shellcheck source=../lib.sh
. "$SCRIPTS_DIR/lib.sh"

TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/check-packages.XXXXXXXX") || exit 1
trap 'rm -rf "$TEST_TMP"' EXIT
REPO="$TEST_TMP/repo"
BIN="$TEST_TMP/bin"
LOG="$TEST_TMP/nix.log"
mkdir -p "$REPO/tooling/scripts" "$BIN"
cp "$SCRIPTS_DIR/check-packages.sh" "$REPO/tooling/scripts/check-packages.sh"
cp "$SCRIPTS_DIR/lib.sh" "$REPO/tooling/scripts/lib.sh"

{
  printf '#!%s\n' "$BASH"
  cat << 'EOF'
set -euo pipefail
case "${1:-}" in
  eval)
    printf '%s\n' "${FAKE_ATTRS:-[\"alpha\",\"beta\",\"default\"]}"
    ;;
  build)
    printf '%s\n' "$*" >> "$FAKE_NIX_LOG"
    case " $* " in
      *' .#packages.x86_64-linux.broken '*) printf 'broken package\n' >&2; exit 1 ;;
    esac
    ;;
  *)
    printf 'unexpected nix invocation: %s\n' "$*" >&2
    exit 2
    ;;
esac
EOF
} > "$BIN/nix"
chmod +x "$BIN/nix"
export PATH="$BIN:$PATH"
export FAKE_NIX_LOG="$LOG"
SCRIPT="$REPO/tooling/scripts/check-packages.sh"
run_gate() {
  rc=0
  GATE_OUTPUT=$(cd "$REPO" && bash "$SCRIPT" "$@") || rc=$?
}

echo '1. default gate builds every non-default package attr'
: > "$LOG"
run_gate
assert "$rc" 'default build succeeds'
check grep -Fq '.#packages.x86_64-linux.alpha' "$LOG"
assert "$rc" 'alpha is built'
check grep -Fq '.#packages.x86_64-linux.beta' "$LOG"
assert "$rc" 'beta is built'
if grep -Fq '.#packages.x86_64-linux.default' "$LOG"; then
  check false
else
  check true
fi
assert "$rc" 'default alias is excluded'

echo '2. named subset and unknown names'
: > "$LOG"
run_gate beta
assert "$rc" 'named build succeeds'
check grep -Fq '.#packages.x86_64-linux.beta' "$LOG"
assert "$rc" 'named package is built'
if grep -Fq '.#packages.x86_64-linux.alpha' "$LOG"; then
  check false
else
  check true
fi
assert "$rc" 'unnamed package is not built'
: > "$LOG"
run_gate nope
assert_fails "$rc" 'unknown package is rejected'
check test ! -s "$LOG"
assert "$rc" 'unknown package never reaches nix build'

echo '3. build failures propagate'
export FAKE_ATTRS='["alpha","beta","broken","default"]'
: > "$LOG"
run_gate broken
assert_fails "$rc" 'broken package fails the gate'
check grep -Fq '.#packages.x86_64-linux.broken' "$LOG"
assert "$rc" 'broken package was attempted'
export FAKE_ATTRS='["alpha","beta","default"]'

echo '4. dry-run, list and help modes'
: > "$LOG"
run_gate --dry-run alpha
assert "$rc" 'dry-run succeeds'
check grep -Fq -- '--dry-run' "$LOG"
assert "$rc" 'dry-run is forwarded to nix build'
: > "$LOG"
run_gate --list
assert "$rc" 'list succeeds'
check contains "$GATE_OUTPUT" alpha
assert "$rc" 'list includes alpha'
check contains "$GATE_OUTPUT" beta
assert "$rc" 'list includes beta'
check test ! -s "$LOG"
assert "$rc" 'list never builds'
run_gate --help
assert "$rc" 'help succeeds'
check contains "$GATE_OUTPUT" 'Usage:'
assert "$rc" 'help prints usage'

summary 'check-packages gate'
