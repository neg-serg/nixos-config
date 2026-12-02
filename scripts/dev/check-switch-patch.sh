#!/usr/bin/env bash
# Guard: the user-switch fingerprint must fail open without opening user-controlled
# leaf files as root, and its stamp must never survive an unhashable/failed switch.
#
# The daemon-reload and sysinit fingerprint optimizations were removed after
# review: their stamps could outlive the state that produced them, and submitting
# a sysinit job is not waiting for its completion. Reintroducing either requires
# a separate completion/invalidation protocol and corresponding behavioral tests.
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

# 1. One static shell program: the user-controlled home path travels through
# argv, never through shell source interpolation.
count_shell=$(grep -cF -- 'set -euo pipefail' "$patch" || true)
if [ "$count_shell" -ne 1 ]; then
  echo "switch patch guard: expected one fingerprint script under 'set -euo pipefail', found $count_shell" >&2
  fail=1
fi
want "a static shell program" 'let script = r#"'
forbid "shell source interpolation" '^\+    let script = format!'
want "an argv zero for the shell program" '.arg("user-switch-fingerprint")'
want "the home path passed as an argument" '.arg(home)'

# 2. Root-owned inputs reject special files before sha256sum follows symlinks.
want "non-directory root entries" 'find "$d" ! -type d -print0'
want "the root regular-file precheck" '[ -f "$p" ] || exit 1'
forbid "blind xargs sha256sum without a regular-file precheck" 'xargs -0 -r sha256sum'

# 3. The home precheck accepts only a real directory or a proven NotFound. The
# shell rechecks the directory, then hashes only canonical immutable store links.
want "the top-level home metadata check" 'match std::fs::symlink_metadata(&home)'
want "a non-directory home failure" 'Ok(_) => return None,'
want "the proven NotFound case" 'Err(err) if err.kind() == std::io::ErrorKind::NotFound => home.clear(),'
want "a metadata error failure" 'Err(_) => return None,'
want "the home directory recheck" '[ -d "$home" ] || exit 1'
want "the home symlink-only policy" '[ -L "$p" ] || exit 1'
want "canonical target resolution" 'target=$(readlink -e -- "$p") || exit 1'
want "the store component boundary and regular-file check" '/nix/store/*) [ -f "$target" ] || exit 1 ;;'
want "NUL-framed home records" 'printf "L\0%s\0%s\0" "$p" "$target"'

# 4. A full switch invalidates the old stamp first; an invalidation failure
# blocks activation, and only a successful switch may write a fresh fingerprint.
want "stamp invalidation before a full switch" 'match std::fs::remove_file(&stamp)'
want "an invalidation error report" 'Failed to invalidate user-switch stamp for {name}'
want "a failed invalidation setting the exit code" 'exit_code = 4;'
want "a successful-switch-only stamp write" '} else if let Some(now) = fingerprint {'

# 5. These optimizations need their own completion/invalidation protocol; do not
# reintroduce them under the user-switch guard.
forbid "daemon-reload fingerprint returned without a completion protocol" 'daemon_reload_fingerprint|daemon-reload\.stamp'
forbid "sysinit fingerprint returned without a completion protocol" 'sysinit_reactivation_fingerprint|sysinit-reactivation\.stamp'

if [ "$fail" -ne 0 ]; then
  echo "switch patch guard: FAILED" >&2
  exit 1
fi
echo "switch patch guard: OK"
