#!/usr/bin/env bash
# Hermetic regression for the tier-B canonical cache: all representations of
# one standard answer set share one live evaluation and one proof record.
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/eval-gate-cache.XXXXXXXX") || exit 1
trap 'rm -rf "$TEST_TMP"' EXIT
REPO="$TEST_TMP/repo"
CACHE="$TEST_TMP/cache"
COUNT="$TEST_TMP/eval-count"
ANSWER='{"drvPath":"/nix/store/test.drv","label":"test-label","name":"test-system","system":"x86_64-linux","toplevel":"/nix/store/test-system"}'
mkdir -p "$REPO/scripts/dev" "$CACHE"
cp "$SCRIPT_DIR/nixos-eval-gate.sh" "$REPO/scripts/dev/nixos-eval-gate.sh"
cp "$SCRIPT_DIR/lib.sh" "$REPO/scripts/dev/lib.sh"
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
chmod +x "$TEST_TMP/nix" "$REPO/scripts/dev/nixos-eval-gate.sh"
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
GATE="$REPO/scripts/dev/nixos-eval-gate.sh"

echo '1. standard tier-B representations share one canonical evaluation'
plain=$(bash "$GATE" --drv) || rc=$?
assert "${rc:-0}" 'plain drvPath call succeeds'
[ "$plain" = /nix/store/test.drv ]
assert $? 'plain output remains the raw drvPath'
field=$(bash "$GATE" --drv --field drvPath) || rc=$?
[ "$field" = "$plain" ]
assert $? 'field output is byte-identical to plain output'
json=$(bash "$GATE" --drv --json) || rc=$?
[ "$json" = "$ANSWER" ]
assert $? 'JSON output bytes are preserved'
[ "$(cat "$COUNT")" -eq 1 ]
assert $? 'all three representations perform one live eval'
key_plain=$(bash "$GATE" --drv --print-key)
key_field=$(bash "$GATE" --drv --field drvPath --print-key)
key_json=$(bash "$GATE" --drv --json --print-key)
[ "$key_plain" = "$key_field" ] && [ "$key_field" = "$key_json" ]
assert $? 'representation does not change the tree key'

echo '2. the canonical entry retains a complete proof record'
record="$CACHE/$key_plain.record"
[ -f "$record" ]
assert $? 'one proof record exists beside the canonical answer'
grep -F 'key_format v5' "$record" > /dev/null
assert $? 'record names the canonical key format'
grep -F 'selector json' "$record" > /dev/null
assert $? 'record describes the stored canonical JSON answer'
grep -F "answer $ANSWER" "$record" > /dev/null
assert $? 'record retains the full evaluated answer'
grep -F 'shape plain' "$record" > /dev/null
assert $? 'record retains the actual evaluation shape'
grep -F '# key material:' "$record" > /dev/null
assert $? 'record retains exact key material'

echo '3. corruption and tree changes force safe re-evaluation'
printf 'corrupt\n' > "$CACHE/$key_plain"
plain_after=$(bash "$GATE" --drv) || rc=$?
[ "$plain_after" = /nix/store/test.drv ]
assert $? 'a malformed canonical entry is never returned as a path'
[ "$(cat "$COUNT")" -eq 2 ]
assert $? 'a malformed canonical entry re-evaluates once'
printf '# changed\n' >> "$REPO/flake.nix"
json_after=$(bash "$GATE" --drv --json) || rc=$?
[ "$json_after" = "$ANSWER" ]
assert $? 'a changed tree still returns the full JSON answer'
[ "$(cat "$COUNT")" -eq 3 ]
assert $? 'a changed tree invalidates the canonical entry'

echo '4. no-cache mode keeps output semantics'
no_cache=$(bash "$GATE" --no-cache --drv) || rc=$?
[ "$no_cache" = /nix/store/test.drv ]
assert $? 'no-cache plain output is unchanged'
no_cache_json=$(bash "$GATE" --no-cache --drv --json) || rc=$?
[ "$no_cache_json" = "$ANSWER" ]
assert $? 'no-cache JSON output is unchanged'
[ "$(cat "$COUNT")" -eq 5 ]
assert $? 'no-cache calls always evaluate and never reuse the entry'

summary 'nixos-eval-gate canonical cache'
