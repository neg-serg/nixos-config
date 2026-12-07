#!/usr/bin/env bash
# Hermetic regression for the tier-B canonical cache: all representations of
# one standard answer set share one live evaluation and one proof record.
set -uo pipefail

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPTS_DIR=$(dirname "$TESTS_DIR")
# shellcheck source=../lib.sh
. "$SCRIPTS_DIR/lib.sh"

TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/eval-gate-cache.XXXXXXXX") || exit 1
trap 'rm -rf "$TEST_TMP"' EXIT
REPO="$TEST_TMP/repo"
CACHE="$TEST_TMP/cache"
COUNT="$TEST_TMP/eval-count"
ANSWER='{"drvPath":"/nix/store/test.drv","label":"test-label","name":"test-system","system":"x86_64-linux","toplevel":"/nix/store/test-system"}'
mkdir -p "$REPO/tooling/scripts/eval-gate" "$CACHE"
cp "$SCRIPTS_DIR/nixos-eval-gate.sh" "$REPO/tooling/scripts/nixos-eval-gate.sh"
# The entry sources tooling/scripts/eval-gate/*.sh from its own directory, so the
# scratch repo needs the same layout; copying only the entry would fail on a
# missing source with a misleading evaluation error.
cp "$SCRIPTS_DIR"/eval-gate/*.sh "$REPO/tooling/scripts/eval-gate/"
printf '{ }\n' > "$REPO/flake.nix"
printf '%s\n' "$ANSWER" > "$TEST_TMP/answer.json"
printf '0\n' > "$COUNT"

printf '#!%s\n' "$BASH" > "$TEST_TMP/nix"
cat >> "$TEST_TMP/nix" << 'EOF'
set -euo pipefail
if [ "${1:-}" = --version ]; then
  echo 'nix (Nix) 2.99-test'
  exit 0
fi
if [ "${1:-}" = eval ] && [ "${2:-}" = --expr ]; then
  echo false
  exit 0
fi
count=$(cat "$FAKE_EVAL_COUNT" 2> /dev/null || echo 0)
printf '%s\n' "$((count + 1))" > "$FAKE_EVAL_COUNT"
case " $* " in
  *' --json '*) cat "$FAKE_ANSWER" ;;
  *) printf '/nix/store/test.drv\n' ;;
esac
EOF
chmod +x "$TEST_TMP/nix" "$REPO/tooling/scripts/nixos-eval-gate.sh"
git -C "$REPO" init -q
git -C "$REPO" config user.name Test
git -C "$REPO" config user.email test@example.invalid
git -C "$REPO" add .
git -C "$REPO" commit -qm init

export FAKE_EVAL_COUNT="$COUNT"
export FAKE_ANSWER="$TEST_TMP/answer.json"
export EVAL_GATE_CACHE_DIR="$CACHE"
export EVAL_GATE_PARALLEL=off
export NIX="$TEST_TMP/nix"
GATE="$REPO/tooling/scripts/nixos-eval-gate.sh"
run_gate() {
  rc=0
  GATE_OUTPUT=$(bash "$GATE" "$@") || rc=$?
}

echo '1. standard tier-B representations share one canonical evaluation'
run_gate --drv
plain=$GATE_OUTPUT
assert "$rc" 'plain drvPath call succeeds'
check [ "$plain" = /nix/store/test.drv ]
assert "$rc" 'plain output remains the raw drvPath'
run_gate --drv --field drvPath
field=$GATE_OUTPUT
check [ "$field" = "$plain" ]
assert "$rc" 'field output is byte-identical to plain output'
run_gate --drv --json
json=$GATE_OUTPUT
check [ "$json" = "$ANSWER" ]
assert "$rc" 'JSON output bytes are preserved'
check [ "$(cat "$COUNT")" -eq 1 ]
assert "$rc" 'all three representations perform one live eval'
key_plain=$(bash "$GATE" --drv --print-key)
key_field=$(bash "$GATE" --drv --field drvPath --print-key)
key_json=$(bash "$GATE" --drv --json --print-key)
check [ "$key_plain" = "$key_field" ]
assert "$rc" 'plain and field representations share the tree key'
check [ "$key_field" = "$key_json" ]
assert "$rc" 'field and JSON representations share the tree key'

echo '2. the canonical entry retains a complete proof record'
record="$CACHE/$key_plain.record"
check [ -f "$record" ]
assert "$rc" 'one proof record exists beside the canonical answer'
check grep -Fq 'key_format v5' "$record"
assert "$rc" 'record names the canonical key format'
check grep -Fq 'selector json' "$record"
assert "$rc" 'record describes the stored canonical JSON answer'
check grep -Fq "answer $ANSWER" "$record"
assert "$rc" 'record retains the full evaluated answer'
check grep -Fq 'shape plain' "$record"
assert "$rc" 'record retains the actual evaluation shape'
check grep -Fq '# key material:' "$record"
assert "$rc" 'record retains exact key material'

echo '3. corruption and tree changes force safe re-evaluation'
printf 'corrupt\n' > "$CACHE/$key_plain"
run_gate --drv
plain_after=$GATE_OUTPUT
check [ "$plain_after" = /nix/store/test.drv ]
assert "$rc" 'a malformed canonical entry is never returned as a path'
check [ "$(cat "$COUNT")" -eq 2 ]
assert "$rc" 'a malformed canonical entry re-evaluates once'

semantic_cases=(
  '{"label":"x","drvPath":"","toplevel":"/nix/store/test-system","name":"x","system":"x86_64-linux"}'
  '{"label":"x","drvPath":"/nix/store/test.drv\ninjected","toplevel":"/nix/store/test-system","name":"x","system":"x86_64-linux"}'
  '{"label":"x","drvPath":"/tmp/test.drv","toplevel":"/nix/store/test-system","name":"x","system":"x86_64-linux"}'
)
expected_count=3
for payload in "${semantic_cases[@]}"; do
  printf '%s\n' "$payload" > "$CACHE/$key_plain"
  run_gate --drv
  semantic_output=$GATE_OUTPUT
  check [ "$semantic_output" = /nix/store/test.drv ]
  assert "$rc" "semantically malformed canonical entry $expected_count is never returned"
  check [ "$(cat "$COUNT")" -eq "$expected_count" ]
  assert "$rc" "semantically malformed canonical entry $expected_count re-evaluates"
  expected_count=$((expected_count + 1))
done

printf '# changed\n' >> "$REPO/flake.nix"
run_gate --drv --json
json_after=$GATE_OUTPUT
check [ "$json_after" = "$ANSWER" ]
assert "$rc" 'a changed tree still returns the full JSON answer'
check [ "$(cat "$COUNT")" -eq 6 ]
assert "$rc" 'a changed tree invalidates the canonical entry'

echo '4. no-cache mode keeps output semantics'
run_gate --no-cache --drv
no_cache=$GATE_OUTPUT
check [ "$no_cache" = /nix/store/test.drv ]
assert "$rc" 'no-cache plain output is unchanged'
run_gate --no-cache --drv --json
no_cache_json=$GATE_OUTPUT
check [ "$no_cache_json" = "$ANSWER" ]
assert "$rc" 'no-cache JSON output is unchanged'
check [ "$(cat "$COUNT")" -eq 8 ]
assert "$rc" 'no-cache calls always evaluate and never reuse the entry'

echo '5. the .tack lock is part of the tier-A key'
mkdir -p "$REPO/.tack"
printf '{"nixpkgs":{"rev":"a"}}\n' > "$REPO/.tack/pins.lock.json"
run_gate --label
label_a=$GATE_OUTPUT
assert "$rc" 'a tack lock state evaluates once'
check [ "$(cat "$COUNT")" -eq 9 ]
printf '{"nixpkgs":{"rev":"b"}}\n' > "$REPO/.tack/pins.lock.json"
run_gate --label
check [ "$GATE_OUTPUT" = "$label_a" ]
assert "$rc" 'a changed tack lock still answers the label'
check [ "$(cat "$COUNT")" -eq 10 ]
assert "$rc" 'a changed tack lock invalidates the tier-A entry'

summary 'nixos-eval-gate canonical cache'
