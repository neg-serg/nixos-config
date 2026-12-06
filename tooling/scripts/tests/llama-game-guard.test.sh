#!/usr/bin/env bash
# Execute the guard's actual is_gaming function against controlled cmdlines.
set -euo pipefail
REAL_PGREP=${1:?usage: llama-game-guard.test.sh <real-pgrep> <game-guard>}
GAME_GUARD=${2:?usage: llama-game-guard.test.sh <real-pgrep> <game-guard>}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/game-guard.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT
export REAL_PGREP
export PGREP_CALLS="$TMP/calls"

# Stop before the infinite unload loop; only initialization and is_gaming run.
# shellcheck source=/dev/null
source <(sed '/^while true; do$/,$d' "$GAME_GUARD")

# writeShellApplication pins PATH, so intercept at shell-function scope.
pgrep() {
  printf 'call\n' >> "$PGREP_CALLS"
  "$REAL_PGREP" "$@"
}

run_case() {
  local name=$1 expected=$2 argv0=$3 pid status calls
  bash -c 'exec -a "$1" "$2" -c "while :; do sleep 30; done"' _ "$argv0" "$BASH" &
  pid=$!
  sleep 0.05
  : > "$PGREP_CALLS"
  if is_gaming; then status=0; else status=$?; fi
  kill "$pid" 2> /dev/null || true
  wait "$pid" 2> /dev/null || true
  if [ "$status" -ne "$expected" ]; then
    echo "$name: status $status, expected $expected" >&2
    exit 1
  fi
  calls=$(wc -l < "$PGREP_CALLS")
  if [ "$calls" -ne 1 ]; then
    echo "$name: $calls pgrep scans, expected exactly one" >&2
    exit 1
  fi
  echo "$name: status $expected with one process scan"
}

run_case gamescope 0 /tmp/gamescope
run_case native-game 0 /tmp/steamapps/common/example-game
run_case proton-exe 0 /tmp/example.exe
run_case steam-launch-wrapper 0 /tmp/steam-launch-wrapper
run_case pressure-vessel-negative 1 /tmp/pressure-vessel/srt-bwrap
run_case steam-client-negative 1 /tmp/steam
