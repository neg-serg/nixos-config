#!/usr/bin/env bash
# Offline regression test for flake-bump-own.sh. A temporary git repository,
# fixture .tack pins, fake tack/nix and a fake tier-B gate make every scenario
# hermetic.
set -uo pipefail

SOURCE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
. "$SOURCE_DIR/lib.sh"

TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/flake-bump-own-test.XXXXXX")
trap 'rm -rf "$TEST_TMP"' EXIT

A_OLD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
A_NEW=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
D_OLD=cccccccccccccccccccccccccccccccccccccccc
D_NEW=dddddddddddddddddddddddddddddddddddddddd
U_OLD=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
U_NEW=ffffffffffffffffffffffffffffffffffffffff
O_OLD=1111111111111111111111111111111111111111
O_NEW=2222222222222222222222222222222222222222
INITIAL_STATE=aaaaaaaa,cccccccc,eeeeeeee,11111111

expect_eq() {
  local want=$1 got=$2 desc=$3
  if [ "$want" = "$got" ]; then
    assert 0 "$desc"
  else
    assert 1 "$desc (expected '$want', got '$got')"
  fi
}

expect_contains() {
  local file=$1 needle=$2 desc=$3
  if contains "$(< "$file")" "$needle"; then
    assert 0 "$desc"
  else
    assert 1 "$desc (missing '$needle')"
  fi
}

line_count() {
  local file=$1
  if [ -f "$file" ]; then wc -l < "$file"; else printf '0\n'; fi
}

lock_rev() {
  jq -r --arg name "$2" '.[$name].rev // empty' "$1/.tack/pins.lock.json"
}

# The fake accepts `tack update PIN...` and rejects the argument-less form,
# which would move every pin. It rewrites only .tack/pins.lock.json: the script
# snapshots and restores the whole .tack directory, so any other file created
# under .tack would disappear on the next rollback.
mkdir -p "$TEST_TMP/fake-bin"
printf '#!%s\n' "$BASH" > "$TEST_TMP/fake-bin/tack"
cat >> "$TEST_TMP/fake-bin/tack" << 'EOF'
set -euo pipefail
case "${1:-}" in
  update)
    shift
    [ "$#" -gt 0 ] || exit 65
    ;;
  *)
    exit 64
    ;;
esac
state=$(jq -r '[.["aurora-plugins"].rev[0:8], .["dsh-app"].rev[0:8], .["aurora"].rev[0:8], .["nix-optimized"].rev[0:8]] | join(",")' .tack/pins.lock.json)
printf 'update:%s:%s\n' "$*" "$state" >> "$FAKE_TACK_LOG"
if [ "${FAKE_TACK_NOOP:-0}" -eq 0 ]; then
  for input in "$@"; do
    case "$input" in
      aurora-plugins) rev=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
      dsh-app) rev=dddddddddddddddddddddddddddddddddddddddd ;;
      aurora) rev=ffffffffffffffffffffffffffffffffffffffff ;;
      nix-optimized) rev=2222222222222222222222222222222222222222 ;;
      *) exit 66 ;;
    esac
    jq --arg name "$input" --arg rev "$rev" \
      '.[$name].rev = $rev' .tack/pins.lock.json > "$FAKE_TACK_TMP"
    mv "$FAKE_TACK_TMP" .tack/pins.lock.json
  done
fi
if [ "$#" -gt 1 ] && [ "${FAKE_TACK_BATCH_FAIL:-0}" -eq 1 ]; then
  exit 1
fi
EOF
chmod +x "$TEST_TMP/fake-bin/tack"

# The fake accepts only the single build gate the script runs
# (`nix build .#aurora --no-link`); every pin move must go through `tack`, so a
# `nix flake update` fallback cannot slip through.
printf '#!%s\n' "$BASH" > "$TEST_TMP/fake-bin/nix"
cat >> "$TEST_TMP/fake-bin/nix" << 'EOF'
set -euo pipefail
[ "${1:-}" = build ] || exit 64
shift
[ "${1:-}" = '.#aurora' ] && [ "${2:-}" = --no-link ] || exit 67
printf 'build:%s\n' "$1" >> "$FAKE_BUILD_LOG"
if [ "${FAKE_BUILD_FAIL:-0}" -eq 1 ]; then
  printf 'synthetic aurora build failure\n' >&2
  exit 1
fi
printf '/nix/store/fake-aurora\n'
exit 0
EOF
chmod +x "$TEST_TMP/fake-bin/nix"

# This is deliberately the same tier-B interface used by production. It never
# invokes nix; its log records the exact pin state presented for evaluation.
printf '#!%s\n' "$BASH" > "$TEST_TMP/fake-eval"
cat >> "$TEST_TMP/fake-eval" << 'EOF'
set -euo pipefail
[ "$#" -eq 1 ] && [ "$1" = --drv ] || exit 64
state=$(jq -r '[.["aurora-plugins"].rev[0:8], .["dsh-app"].rev[0:8], .["aurora"].rev[0:8], .["nix-optimized"].rev[0:8]] | join(",")' .tack/pins.lock.json)
printf 'eval:%s\n' "$state" >> "$FAKE_EVAL_LOG"
if [ "${FAKE_EVAL_BATCH_FAIL:-0}" -eq 1 ] && [ ! -e "$FAKE_EVAL_MARKER" ]; then
  : > "$FAKE_EVAL_MARKER"
  printf 'synthetic batch evaluation failure\n' >&2
  exit 1
fi
if [ -n "${FAKE_EVAL_FAIL_INPUT:-}" ]; then
  case "$FAKE_EVAL_FAIL_INPUT" in
    aurora-plugins) want=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    dsh-app) want=dddddddddddddddddddddddddddddddddddddddd ;;
    aurora) want=ffffffffffffffffffffffffffffffffffffffff ;;
    nix-optimized) want=2222222222222222222222222222222222222222 ;;
    *) exit 66 ;;
  esac
  got=$(jq -r --arg name "$FAKE_EVAL_FAIL_INPUT" '.[$name].rev' .tack/pins.lock.json)
  if [ "$got" = "$want" ]; then
    printf 'synthetic evaluation failure for %s\n' "$FAKE_EVAL_FAIL_INPUT" >&2
    exit 1
  fi
fi
printf '/nix/store/fake-toplevel.drv\n'
EOF
chmod +x "$TEST_TMP/fake-eval"

new_repo() {
  local name=$1
  REPO="$TEST_TMP/$name"
  mkdir -p "$REPO/tooling/scripts" "$REPO/test-bin" "$REPO/.tack"
  cp "$SOURCE_DIR/flake-bump-own.sh" "$SOURCE_DIR/lib.sh" "$REPO/tooling/scripts/"
  cp "$TEST_TMP/fake-eval" "$REPO/tooling/scripts/nixos-eval-gate.sh"
  cp "$TEST_TMP/fake-bin/nix" "$TEST_TMP/fake-bin/tack" "$REPO/test-bin/"
  chmod +x "$REPO/tooling/scripts/flake-bump-own.sh" "$REPO/tooling/scripts/nixos-eval-gate.sh"
  # Only the lock matters to the script; pins.toml and default.nix exist so the
  # final `git add` has a complete tack unit to stage.
  cat > "$REPO/.tack/pins.toml" << 'EOF'
# Fixture pins for the offline regression test.
[inputs.aurora]
url = "git+https://example.invalid/aurora"

[inputs.aurora-plugins]
url = "git+https://example.invalid/aurora-plugins"

[inputs.dsh-app]
url = "git+https://example.invalid/dsh-app"

[inputs.nix-optimized]
url = "git+https://example.invalid/nix-optimized"
EOF
  cat > "$REPO/.tack/default.nix" << 'EOF'
# Fixture tack resolver; the fake eval gate replaces it.
{ }: { }
EOF
  cat > "$REPO/.tack/pins.lock.json" << EOF
{
  "aurora": {
    "type": "git",
    "url": "ssh://git@example.invalid/aurora",
    "ref": "HEAD",
    "rev": "$U_OLD",
    "narHash": "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
  },
  "aurora-plugins": {
    "type": "git",
    "url": "https://example.invalid/aurora-plugins",
    "ref": "HEAD",
    "rev": "$A_OLD",
    "narHash": "sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB="
  },
  "dsh-app": {
    "type": "git",
    "url": "https://example.invalid/dsh-app",
    "ref": "HEAD",
    "rev": "$D_OLD",
    "narHash": "sha256-CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC="
  },
  "nix-optimized": {
    "type": "git",
    "url": "https://example.invalid/nix-optimized",
    "ref": "HEAD",
    "rev": "$O_OLD",
    "narHash": "sha256-DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD="
  }
}
EOF
  git init -q -b main "$REPO"
  git -C "$REPO" config user.name Test
  git -C "$REPO" config user.email test@example.invalid
  git -C "$REPO" config core.hooksPath /dev/null
  git -C "$REPO" add .tack tooling test-bin
  git -C "$REPO" commit -q -m fixture
  INITIAL_HEAD=$(git -C "$REPO" rev-parse HEAD)
}

run_bump() {
  (
    cd "$REPO" || exit 70
    PATH="$REPO/test-bin:$PATH" \
      FAKE_TACK_LOG="$REPO/tack.log" \
      FAKE_TACK_TMP="$TEST_TMP/pins.lock.json.new" \
      FAKE_EVAL_LOG="$REPO/eval.log" \
      FAKE_EVAL_MARKER="$REPO/batch-eval-failed" \
      FAKE_TACK_BATCH_FAIL="${FAKE_TACK_BATCH_FAIL:-0}" \
      FAKE_TACK_NOOP="${FAKE_TACK_NOOP:-0}" \
      FAKE_EVAL_BATCH_FAIL="${FAKE_EVAL_BATCH_FAIL:-0}" \
      FAKE_EVAL_FAIL_INPUT="${FAKE_EVAL_FAIL_INPUT:-}" \
      FAKE_BUILD_LOG="$REPO/build.log" \
      FAKE_BUILD_FAIL="${FAKE_BUILD_FAIL:-0}" \
      bash "$REPO/tooling/scripts/flake-bump-own.sh" "$@"
  ) > "$REPO/output.log" 2>&1
  RUN_STATUS=$?
}

printf '1. successful batch updates, evaluates and builds once\n'
new_repo success
run_bump
expect_eq 0 "$RUN_STATUS" 'batch succeeds'
expect_eq 1 "$(line_count "$REPO/tack.log")" 'one tack update invocation'
expect_eq 1 "$(line_count "$REPO/eval.log")" 'one tier-B evaluation'
expect_eq 1 "$(line_count "$REPO/build.log")" 'one aurora build'
expect_eq 'build:.#aurora' "$(< "$REPO/build.log")" 'the build check targets the player package'
expect_eq "update:aurora aurora-plugins dsh-app:$INITIAL_STATE" "$(< "$REPO/tack.log")" 'all locked default pins are updated together'
expect_eq "$A_NEW" "$(lock_rev "$REPO" aurora-plugins)" 'aurora-plugins stays moved'
expect_eq "$D_NEW" "$(lock_rev "$REPO" dsh-app)" 'dsh-app stays moved'
expect_eq "$U_NEW" "$(lock_rev "$REPO" aurora)" 'aurora is bumped by default'
expect_eq "$O_OLD" "$(lock_rev "$REPO" nix-optimized)" 'nix-optimized stays untouched by default'
expect_contains "$REPO/output.log" 'aurora-plugins: aaaaaaaa -> bbbbbbbb' 'moved report keeps first transition'
expect_contains "$REPO/output.log" 'dsh-app: cccccccc -> dddddddd' 'moved report keeps second transition'
expect_contains "$REPO/output.log" 'not bumped (opt-in)' 'the opt-in input is named'
expect_contains "$REPO/output.log" 'nix-optimized (pass --all' 'the opt-in note names nix-optimized'
expect_eq 2 "$(git -C "$REPO" rev-list --count HEAD)" 'successful batch commits the lock'
expect_eq '.tack/pins.lock.json' "$(git -C "$REPO" diff-tree --no-commit-id --name-only -r HEAD)" 'the commit carries the tack lock'
expect_eq '[flake] Bump own project inputs' "$(git -C "$REPO" log -1 --format=%s)" 'commit subject is unchanged'
expect_contains "$REPO/output.log" 'flake-bump-own: committed' 'commit is reported'

printf '2. batch eval failure restores the lock and localizes rejection\n'
new_repo eval-fallback
FAKE_EVAL_BATCH_FAIL=1 FAKE_EVAL_FAIL_INPUT=dsh-app run_bump
expect_eq 1 "$RUN_STATUS" 'an individually rejected input keeps failure status'
expect_eq 4 "$(line_count "$REPO/tack.log")" 'batch plus three per-input updates'
expect_eq 4 "$(line_count "$REPO/eval.log")" 'batch plus three per-input tier-B evaluations'
expect_eq 1 "$(line_count "$REPO/build.log")" 'the accepted aurora pin still builds'
mapfile -t updates < "$REPO/tack.log"
expect_eq "update:aurora:$INITIAL_STATE" "${updates[1]:-missing}" 'original lock is restored before fallback'
expect_eq 'update:aurora-plugins:aaaaaaaa,cccccccc,ffffffff,11111111' "${updates[2]:-missing}" 'accepted fallback update survives the next rejection'
expect_eq 'update:dsh-app:bbbbbbbb,cccccccc,ffffffff,11111111' "${updates[3]:-missing}" 'rejected input keeps the accepted ones in place'
expect_eq "$A_NEW" "$(lock_rev "$REPO" aurora-plugins)" 'individually valid input is retained'
expect_eq "$U_NEW" "$(lock_rev "$REPO" aurora)" 'aurora is retained'
expect_eq "$D_OLD" "$(lock_rev "$REPO" dsh-app)" 'individually rejected input is rolled back'
expect_contains "$REPO/output.log" 'aurora-plugins: aaaaaaaa -> bbbbbbbb' 'fallback reports accepted transition'
expect_contains "$REPO/output.log" 'dsh-app: toplevel eval failed' 'fallback names the rejected input'
expect_eq 2 "$(git -C "$REPO" rev-list --count HEAD)" 'accepted fallback updates are committed'

printf '3. batch update failure also restores before fallback\n'
new_repo update-fallback
FAKE_TACK_BATCH_FAIL=1 run_bump
expect_eq 0 "$RUN_STATUS" 'valid individual updates succeed after batch update failure'
expect_eq 4 "$(line_count "$REPO/tack.log")" 'failed batch plus three individual updates'
expect_eq 3 "$(line_count "$REPO/eval.log")" 'each moved fallback input gets the full eval'
expect_eq 1 "$(line_count "$REPO/build.log")" 'the moved aurora pin builds once'
mapfile -t updates < "$REPO/tack.log"
expect_eq "update:aurora:$INITIAL_STATE" "${updates[1]:-missing}" 'failed update cannot leak batch revisions into fallback'
expect_eq 'update:aurora-plugins:aaaaaaaa,cccccccc,ffffffff,11111111' "${updates[2]:-missing}" 'aurora stays moved for the next fallback update'
expect_eq 'update:dsh-app:bbbbbbbb,cccccccc,ffffffff,11111111' "${updates[3]:-missing}" 'both accepted updates survive'
expect_eq "$A_NEW" "$(lock_rev "$REPO" aurora-plugins)" 'first fallback update is retained'
expect_eq "$D_NEW" "$(lock_rev "$REPO" dsh-app)" 'second fallback update is retained'
expect_eq "$U_NEW" "$(lock_rev "$REPO" aurora)" 'aurora fallback update is retained'

printf '4. no-op remains a clean no-op without evaluation\n'
new_repo no-op
FAKE_TACK_NOOP=1 run_bump
expect_eq 0 "$RUN_STATUS" 'no-op succeeds'
expect_eq 1 "$(line_count "$REPO/tack.log")" 'no-op uses one batch update'
expect_eq 0 "$(line_count "$REPO/eval.log")" 'no-op skips evaluation'
expect_eq 0 "$(line_count "$REPO/build.log")" 'no-op skips the build check'
expect_eq 1 "$(git -C "$REPO" rev-list --count HEAD)" 'no-op creates no commit'
expect_contains "$REPO/output.log" 'flake-bump-own: no own pin moved' 'no-op report is unchanged'
expect_contains "$REPO/output.log" 'not bumped (opt-in)' 'a quiet week still names the opt-in input'
if git -C "$REPO" diff --quiet -- .tack; then assert 0 'no-op leaves lock unchanged'; else assert 1 'no-op leaves lock unchanged'; fi

printf '5. --all and --no-commit keep their semantics\n'
new_repo no-commit-all
run_bump --all --no-commit
expect_eq 0 "$RUN_STATUS" '--all --no-commit succeeds'
expect_eq 1 "$(line_count "$REPO/tack.log")" 'the heavy input joins the same batch'
expect_eq 1 "$(line_count "$REPO/eval.log")" 'the heavy batch also evaluates once'
expect_eq 1 "$(line_count "$REPO/build.log")" 'aurora builds once'
expect_eq "update:aurora aurora-plugins dsh-app nix-optimized:$INITIAL_STATE" "$(< "$REPO/tack.log")" '--all adds only nix-optimized to the default set'
expect_eq "$U_NEW" "$(lock_rev "$REPO" aurora)" 'aurora is moved'
expect_eq "$O_NEW" "$(lock_rev "$REPO" nix-optimized)" 'nix-optimized is moved by --all'
expect_eq "$INITIAL_HEAD" "$(git -C "$REPO" rev-parse HEAD)" '--no-commit creates no commit'
expect_eq ' M .tack/pins.lock.json' "$(git -C "$REPO" status --porcelain --untracked-files=no)" '--no-commit leaves only the lock modified'
expect_contains "$REPO/output.log" '.tack left uncommitted (--no-commit)' '--no-commit report is unchanged'
if contains "$(< "$REPO/output.log")" 'not bumped (opt-in)'; then assert 1 '--all silences the opt-in note'; else assert 0 '--all silences the opt-in note'; fi

printf '6. --allow-skip still avoids updates on a dirty tree\n'
new_repo allow-skip
printf '\n' >> "$REPO/.tack/pins.toml"
run_bump --allow-skip
expect_eq 0 "$RUN_STATUS" 'dirty-tree skip succeeds with --allow-skip'
expect_eq 0 "$(line_count "$REPO/tack.log")" 'dirty-tree skip invokes no updates'
expect_eq 0 "$(line_count "$REPO/eval.log")" 'dirty-tree skip invokes no eval'
expect_contains "$REPO/output.log" 'skipped: working tree is dirty' 'dirty-tree skip reason is unchanged'

printf '7. a broken aurora pin is rejected alone\n'
new_repo build-fallback
FAKE_BUILD_FAIL=1 run_bump
expect_eq 1 "$RUN_STATUS" 'a rejected aurora build keeps failure status'
expect_eq 4 "$(line_count "$REPO/tack.log")" 'failed batch plus three per-input updates'
expect_eq 4 "$(line_count "$REPO/eval.log")" 'the batch and every fallback input are evaluated'
expect_eq 2 "$(line_count "$REPO/build.log")" 'the batch and the fallback both try the build'
mapfile -t updates < "$REPO/tack.log"
expect_eq "update:aurora:$INITIAL_STATE" "${updates[1]:-missing}" 'the failed batch restores the lock first'
expect_eq "$U_OLD" "$(lock_rev "$REPO" aurora)" 'aurora is rolled back'
expect_eq "$A_NEW" "$(lock_rev "$REPO" aurora-plugins)" 'the other inputs still move'
expect_eq "$D_NEW" "$(lock_rev "$REPO" dsh-app)" 'the third input still moves'
expect_contains "$REPO/output.log" 'aurora: package build failed' 'the rejection names the build'
expect_eq 2 "$(git -C "$REPO" rev-list --count HEAD)" 'the remaining bumps are committed'

printf '8. a non-main branch is refused before any update\n'
new_repo branch-skip
git -C "$REPO" switch -q -c feature
run_bump
expect_eq 1 "$RUN_STATUS" 'non-main branch fails without --allow-skip'
expect_contains "$REPO/output.log" 'HEAD is on feature, not main' 'the branch refusal names the branch'
expect_eq 0 "$(line_count "$REPO/tack.log")" 'branch refusal invokes no updates'
run_bump --allow-skip
expect_eq 0 "$RUN_STATUS" '--allow-skip turns the branch refusal into a quiet skip'
expect_contains "$REPO/output.log" 'skipped: HEAD is on feature, not main' 'the branch skip reason is reported'
expect_eq 0 "$(line_count "$REPO/eval.log")" 'branch skip invokes no eval'
expect_eq 1 "$(git -C "$REPO" rev-list --count HEAD)" 'branch skip creates no commit'

# The captured command output is the primary clue when a sandbox-only failure
# prevents the fake tack from even writing its invocation log.
if [ "$fail" -gt 0 ]; then
  for output in "$TEST_TMP"/*/output.log; do
    printf '\n--- %s ---\n' "$output"
    sed 's/^/    /' "$output"
  done
fi

summary 'flake-bump-own.sh regression test'
