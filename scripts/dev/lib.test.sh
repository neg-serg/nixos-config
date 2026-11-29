#!/usr/bin/env bash
# shellcheck disable=SC2154  # pmap_ok/pmap_failed are set by pmap in lib.sh
# Self-test for scripts/dev/lib.sh. It runs through the flake `lib-self-test`
# check and can also be run directly after touching a shared helper:
#
#   bash scripts/dev/lib.test.sh
#
# What it proves, and why each case exists:
#   1. output is replayed in input order even when the items finish in a
#      different order — the gates' reports are read top-to-bottom;
#   2. a failing item does not abort the batch, the counts are exact, and the
#      return status is 1;
#   3. the -j bound is honoured (no more than JOBS items overlap) while the
#      work really happens concurrently (more than one item overlaps);
#   4. NUL-separated input survives names with spaces, which is why the gates
#      feed file lists with -0;
#   5. an empty list is a clean no-op, not a failed batch;
#   6. every supported pyvenv.cfg/version-link shape recovers the right version;
#   7. repair_venv updates all interpreter links and the stdlib home;
#   8. verify_file checks both size and SHA-256 without a silent fallback.
#
# No `set -e` on purpose: case 2 runs a batch that fails, and the test has to
# read that status instead of dying on it.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ck DESC COMMAND...: assert that a command succeeded. The output is shown on
# failure only, so a green run stays short.
ck() {
  local desc=$1
  shift
  if "$@" > "$TMP/ck.out" 2>&1; then
    assert 0 "$desc"
  else
    assert 1 "$desc"
    sed 's/^/       /' "$TMP/ck.out"
  fi
}

echo "1. replay keeps input order, not completion order"
# Descending sleeps: replaying as jobs finish would print 4 3 2 1.
order_one() {
  sleep "0.0$((5 - $1))"
  echo "item $1"
}
pmap -j 4 -- order_one < <(printf '%s\n' 1 2 3 4) > "$TMP/order.out"
mapfile -t got < "$TMP/order.out"
want=("item 1" "item 2" "item 3" "item 4")
ck "order is 1 2 3 4" [ "${got[*]}" = "${want[*]}" ]
ck "4 ok, 0 failed" [ "$pmap_ok" -eq 4 -a "$pmap_failed" -eq 0 ]

echo "2. a failing item does not stop the batch"
sometimes_fail() {
  echo "ran $1"
  # 2 and 4 fail; 1 and 3 must still run.
  case "$1" in 2 | 4) return 1 ;; *) return 0 ;; esac
}
pmap -j 2 -- sometimes_fail < <(printf '%s\n' 1 2 3 4) > "$TMP/fail.out"
rc=$?
mapfile -t got < "$TMP/fail.out"
ck "status is non-zero" [ "$rc" -ne 0 ]
ck "all four items ran" [ "${#got[@]}" -eq 4 ]
ck "2 ok" [ "$pmap_ok" -eq 2 ]
ck "2 failed" [ "$pmap_failed" -eq 2 ]

echo "3. -j bounds concurrency and still overlaps"
# Every item logs start/end; nesting is read from the interleaving. Six items
# sleeping 0.15 s with -j 2: nesting 2 is the design, 6 means the bound is
# ignored, 1 means it ran serially.
log="$TMP/nesting"
overlap_one() {
  echo start >> "$log"
  sleep 0.15
  echo end >> "$log"
}
pmap -j 2 -- overlap_one < <(printf '%s\n' 1 2 3 4 5 6) > /dev/null
mapfile -t lines < "$log"
max=0
cur=0
for line in "${lines[@]}"; do
  if [ "$line" = start ]; then
    cur=$((cur + 1))
    [ "$cur" -gt "$max" ] && max=$cur
  else
    cur=$((cur - 1))
  fi
done
ck "never more than 2 in flight (saw $max)" [ "$max" -le 2 ]
ck "at least 2 in flight (saw $max)" [ "$max" -ge 2 ]

echo "4. NUL-separated input keeps names with spaces"
names="$TMP/a b.txt"
: > "$names"
show_one() { printf '[%s]' "$1"; }
out="$(pmap -0 -j 2 -- show_one < <(printf '%s\0' "$names"))"
ck "space in path survived" [ "$out" = "[$names]" ]

echo "5. an empty item list is a clean no-op"
pmap -j 2 -- show_one < <(printf '') > /dev/null
ck "empty input returns 0" [ "$?" -eq 0 ]
ck "counts stay 0" [ "$pmap_ok" -eq 0 -a "$pmap_failed" -eq 0 ]

echo "6. Python version recovery accepts every supported fixture"
ck "patch version becomes major.minor" [ "$(short_version 3.12.14)" = "3.12" ]
ck "major.minor stays unchanged" [ "$(short_version 3.12)" = "3.12" ]

mkdir -p "$TMP/venv-current/bin"
printf 'version_info = 3.12.14\nversion = 3.11.9\nhome = /old/python3.10/bin\n' > "$TMP/venv-current/pyvenv.cfg"
ck "version_info has priority" [ "$(venv_version "$TMP/venv-current")" = "3.12.14" ]

mkdir -p "$TMP/venv-version/bin"
printf 'version = 3.11.9\n' > "$TMP/venv-version/pyvenv.cfg"
ck "plain version is accepted" [ "$(venv_version "$TMP/venv-version")" = "3.11.9" ]

mkdir -p "$TMP/venv-home/bin"
printf 'home = /old/python3.10.12/bin\n' > "$TMP/venv-home/pyvenv.cfg"
ck "legacy home records major.minor" [ "$(venv_version "$TMP/venv-home")" = "3.10" ]

mkdir -p "$TMP/venv-link/bin"
: > "$TMP/venv-link/pyvenv.cfg"
ln -s /nix/store/gone/bin/python3.13 "$TMP/venv-link/bin/python"
ck "dangling link is the last fallback" [ "$(venv_version "$TMP/venv-link")" = "3.13" ]

mkdir -p "$TMP/venv-empty/bin"
: > "$TMP/venv-empty/pyvenv.cfg"
ck "unknown version stays empty" [ -z "$(venv_version "$TMP/venv-empty")" ]

echo "7. repair_venv updates links and pyvenv.cfg"
mkdir -p "$TMP/repair/bin" "$TMP/python/bin"
printf 'home = /old/bin\n' > "$TMP/repair/pyvenv.cfg"
: > "$TMP/python/bin/python3.12"
repair_venv "$TMP/repair" "$TMP/python/bin/python3.12" 3.12
ck "python points at the selected interpreter" [ "$(readlink "$TMP/repair/bin/python")" = "$TMP/python/bin/python3.12" ]
ck "python3 uses the local trampoline" [ "$(readlink "$TMP/repair/bin/python3")" = "python" ]
ck "versioned python uses the local trampoline" [ "$(readlink "$TMP/repair/bin/python3.12")" = "python" ]
ck "existing home is replaced" [ "$(head -n 1 "$TMP/repair/pyvenv.cfg")" = "home = $TMP/python/bin" ]

mkdir -p "$TMP/repair-append/bin"
printf 'version = 3.12.14\n' > "$TMP/repair-append/pyvenv.cfg"
repair_venv "$TMP/repair-append" "$TMP/python/bin/python3.12" 3.12
ck "missing home is appended" [ "$(tail -n 1 "$TMP/repair-append/pyvenv.cfg")" = "home = $TMP/python/bin" ]

echo "8. verify_file enforces size and requested SHA-256"
printf bad > "$TMP/model"
model_sha=$(sha256sum -- "$TMP/model" | cut -d' ' -f1)
zeros=0000000000000000000000000000000000000000000000000000000000000000
ck "matching size and SHA-256 pass" verify_file "$TMP/model" 3 "$model_sha"
verify_file "$TMP/model" 3 "$zeros"
assert_fails "$?" "same-size content with the wrong SHA-256 fails"
verify_file "$TMP/model" 4 "$model_sha"
assert_fails "$?" "wrong size fails before hashing"
mkdir "$TMP/no-sha"
ln -s "$(command -v stat)" "$TMP/no-sha/stat"
(
  # shellcheck disable=SC2123 # Isolate PATH so sha256sum is genuinely absent.
  PATH="$TMP/no-sha"
  verify_file "$TMP/model" 3 "$zeros"
)
assert_fails "$?" "missing sha256sum cannot skip a requested hash"

summary "lib.sh self-test"
