#!/usr/bin/env bash
# Guard: the switch-to-configuration-ng fingerprint patch must keep the shell
# scripts honest.
#
# Why (commit 4a71eb09): the fingerprint pipeline looked right and hashed
# nothing. `find -L /etc/systemd/system -type f -o -type l -print0` parses as
# `-type f` OR `(-type l -a -print0)`, so the group emitted no paths at all; the
# fstab/crypttab hashes went into `xargs -0` as newline text and were dropped;
# and without pipefail the whole pipeline still exited 0, so every activation
# after the first stored the empty-string hash and skipped PID 1's
# daemon-reload. The same patch also restarted sysinit-reactivation.target in
# its skip branch: `match (unchanged, systemd.restart_unit(...))` evaluates the
# call before matching, so the "skipped" path restarted anyway and threw the job
# path and the error away.
#
# Static on purpose: it needs no nixpkgs source, so it runs in `just check`
# while a nixpkgs bump is rebasing the patch.
#
# Usage: check-switch-patch.sh [patch-file]
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

patch="${1:-}"
if [ -z "$patch" ]; then
  patch="$(repo_root)/packages/overlays/switch-to-configuration-ng-skip-unchanged-user-switch.patch"
fi
[ -f "$patch" ] || {
  echo "switch patch guard: FAILED ($patch is missing)" >&2
  exit 1
}

fail=0
want() {
  if ! grep -qF -- "$2" "$patch"; then
    echo "switch patch guard: missing $1" >&2
    fail=1
  fi
}
forbid() {
  if grep -qE -- "$2" "$patch"; then
    echo "switch patch guard: $1" >&2
    grep -nE -- "$2" "$patch" >&2 || true
    fail=1
  fi
}

# 1. -type/-o grouping: without the parentheses `find` prints nothing for the
#    unit files, and the fingerprint degenerates to a constant.
want "parenthesised find -type/-o group" 'find -L /etc/systemd/system \( -type f -o -type l \) -print0'
forbid "the unparenthesised find form (prints no paths)" '^\+.*find -L /etc/systemd/system -type f -o -type l'

# 2. NUL-separated generator inputs: newline text is dropped by `xargs -0`, and
#    a missing /etc/crypttab must not fail the script.
want "NUL-separated fstab/crypttab paths" "printf '%s\\0' \"\$f\""
want "a skipped (missing) fstab/crypttab entry that cannot fail the script" '|| continue'

# 3. errexit plus pipefail: a failing find/xargs must yield None (fail open) and
#    the caller must then do the full switch. A `{ }` group hides a command's
#    status from pipefail, hence errexit as well - all three scripts.
count_shell=$(grep -cF -- 'set -euo pipefail' "$patch" || true)
if [ "$count_shell" -lt 3 ]; then
  echo "switch patch guard: expected 3 fingerprint scripts under 'set -euo pipefail', found $count_shell" >&2
  fail=1
fi

# 4. The sysinit restart must stay inside the else branch, called once. The
#    tuple form in `match (unchanged, restart_unit(...))` calls RestartUnit
#    eagerly even when the target is unchanged.
want "an if/else skip for sysinit-reactivation.target" 'if sysinit_unchanged {'
forbid "the eager tuple form (restarts even when the fingerprint is unchanged)" 'match \(sysinit_unchanged,'
count_restart=$(grep -cE -- '^\+.*restart_unit\(SYSINIT_REACTIVATION_TARGET' "$patch" || true)
if [ "$count_restart" -ne 1 ]; then
  echo "switch patch guard: expected exactly one restart_unit call for the sysinit target, found $count_restart" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  echo "switch patch guard: FAILED" >&2
  exit 1
fi
echo "switch patch guard: OK"
