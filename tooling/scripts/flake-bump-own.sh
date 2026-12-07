#!/usr/bin/env bash
# Bump the tack pins pointing at neg's own repositories, keep only the bumps that still
# evaluate (and, for aurora, build), then commit the lock — never push: `tack update` without
# names would move nixpkgs too, where one bad pin hides the rest. nix-optimized stays opt-in,
# local git+file pins stay manual, and .tack/pins.lock.json is manual-only, so activation is
# `just switch-sudo`.
#
# The script keeps its old name: the systemd unit and the `features.system.flakeBump`
# flag still say `flake`, and renaming them is a separate change.

# Usage: flake-bump-own.sh [--all] [--no-commit] [--allow-skip]
#   --all         also bump nix-optimized (patched/PGO Nix; hours-long rebuild)
#   --no-commit   leave the updated pins in the working tree for review
#   --allow-skip  exit 0 instead of 1 when the tree is dirty or not on main
#   -h, --help    print this help

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh disable=SC1091
. "$script_dir/lib.sh"

usage() {
  # Print the header's usage block: from `# Usage:` to the end of the comment block.
  awk '/^# Usage:/ { p = 1 } p && !/^#/ { exit } p { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

die() {
  printf 'flake-bump-own: %s\n' "$*" >&2
  exit 1
}

# A precondition the weekly timer should not treat as a failure. Manual runs
# keep the non-zero exit; the timer passes --allow-skip and stays quiet.
skip() {
  if [ "$allow_skip" -eq 1 ]; then
    printf 'flake-bump-own: skipped: %s\n' "$*" >&2
    exit 0
  fi
  die "$*"
}

include_heavy=0
commit=1
allow_skip=0
while [ $# -gt 0 ]; do
  case "$1" in
    --all) include_heavy=1 ;;
    --no-commit) commit=0 ;;
    --allow-skip) allow_skip=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "unknown argument '$1' (see --help)" ;;
  esac
  shift
done

repo=$(repo_root "$(cd -- "$script_dir/../.." && pwd)")
[ -d "$repo/.git" ] || die "$repo is not a git work tree"

branch=$(git -C "$repo" symbolic-ref --quiet --short HEAD || true)
[ "$branch" = main ] || skip "HEAD is on ${branch:-a detached head}, not main"

status=$(git -C "$repo" status --porcelain --untracked-files=no)
[ -z "$status" ] || skip "working tree is dirty; commit or stash the changes first"

command -v nix > /dev/null 2>&1 || die "nix is not on PATH"
command -v tack > /dev/null 2>&1 || die "tack is not on PATH"
command -v jq > /dev/null 2>&1 || die "jq is not on PATH"

gate="$script_dir/nixos-eval-gate.sh"
[ -x "$gate" ] || die "eval gate is missing: $gate"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/flake-bump-own.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
pin_dir="$repo/.tack"
backup="$tmp/tack"

# The lock and the resolver are one unit: restoring half of it leaves nix
# evaluating a lock the pins.toml next to it no longer describes.
save_lock() {
  rm -rf "$backup"
  cp -a "$pin_dir" "$backup"
}

restore_lock() {
  # Copy first, then swap: a failed copy must not leave the checkout without .tack.
  local staging="$pin_dir.restore.$$"
  rm -rf "$staging"
  cp -a "$backup" "$staging"
  rm -rf "$pin_dir"
  mv "$staging" "$pin_dir"
}

lock_rev() {
  [ -f "$pin_dir/pins.lock.json" ] || die "no $pin_dir/pins.lock.json: run tack update once (this checkout predates the tack pins)"
  jq -r --arg name "$1" '.[$name].rev // empty' "$pin_dir/pins.lock.json"
}

# A moved pin that ships compiled code needs a build, not just an eval: the gate below only
# instantiates. aurora is the one such input (Rust + Vulkan), so a pin that evaluates but
# cannot compile is never committed.
build_attr() {
  case "$1" in
    aurora) printf 'aurora' ;;
    *) return 1 ;;
  esac
}

build_ok() {
  local input=$1 attr
  attr=$(build_attr "$input") || return 0
  (cd "$repo" && nix build ".#$attr" --no-link) > /dev/null 2> "$tmp/build.log"
}

# Published own pins bumped by default; each moved pin must keep the toplevel
# evaluating, and a pin named in build_attr() must also build.
inputs=(
  aurora
  aurora-plugins
  dsh-app
  dsh-plugins
  genlc
  hyprscratch
  kitty-font-zoom
  llm-proxy
  lusty
  lazytail
  music-stack
  neg-pkgs
  nix-cache-pin
  nixos-music
  rag-search
  raise
  rsmetrx
  rust-pkgs
  sing-box-proxy
  telegram-notify
  tgchat-rs
  tint
  vicinae-extensions
  webstep
  wellum
  wl
)
# Opt-in: the bump is cheap, the switch after it is not.
if [ "$include_heavy" -eq 1 ]; then
  inputs+=(nix-optimized)
fi

# Inputs deliberately left alone unless --all. The run must name them: a green
# week would otherwise look like "everything is current" while a pin stays put.
opt_in=()
if [ "$include_heavy" -eq 0 ]; then
  opt_in=("nix-optimized (pass --all; the switch after it compiles for hours)")
fi

moved=()
failed=()
locked_inputs=()
declare -A original_rev=()
for input in "${inputs[@]}"; do
  before=$(lock_rev "$input")
  if [ -z "$before" ]; then
    printf 'flake-bump-own: pin %s is not in .tack/pins.lock.json, skipped\n' "$input" >&2
    continue
  fi
  printf 'flake-bump-own: %s at %s\n' "$input" "${before:0:8}"
  locked_inputs+=("$input")
  original_rev["$input"]=$before
done

# The original reject loop is also the fallback for a failed batch. Each backup
# includes earlier accepted inputs, so rejecting one input cannot roll back another.
update_individually() {
  local input before after
  for input in "${locked_inputs[@]}"; do
    before=$(lock_rev "$input")
    save_lock
    if ! (cd "$repo" && tack update "$input" > /dev/null); then
      restore_lock
      failed+=("$input: lock update failed")
      continue
    fi

    after=$(lock_rev "$input")
    if [ "$after" = "$before" ]; then
      printf '  already at %s\n' "${before:0:8}"
      continue
    fi

    printf '  %s -> %s, checking eval\n' "${before:0:8}" "${after:0:8}"
    if ! "$gate" --drv > /dev/null 2> "$tmp/eval.log"; then
      restore_lock
      failed+=("$input: toplevel eval failed")
      tail -3 "$tmp/eval.log" | sed 's/^/  /' >&2
      continue
    fi

    if build_ok "$input"; then
      moved+=("$input: ${before:0:8} -> ${after:0:8}")
    else
      restore_lock
      failed+=("$input: package build failed")
      tail -3 "$tmp/build.log" | sed 's/^/  /' >&2
    fi
  done
}

# One lock update and one full eval replace N evals in the common case; any failure restores
# the exact original lock and falls back to the per-input loop, which isolates rejections.
batch_done=0
if [ "${#locked_inputs[@]}" -eq 0 ]; then
  batch_done=1
else
  save_lock
  if (cd "$repo" && tack update "${locked_inputs[@]}" > /dev/null); then
    batch_moved=()
    for input in "${locked_inputs[@]}"; do
      before=${original_rev["$input"]}
      after=$(lock_rev "$input")
      if [ "$after" = "$before" ]; then
        printf '  already at %s\n' "${before:0:8}"
        continue
      fi
      printf '  %s -> %s, checking eval\n' "${before:0:8}" "${after:0:8}"
      batch_moved+=("$input: ${before:0:8} -> ${after:0:8}")
    done

    if [ "${#batch_moved[@]}" -eq 0 ]; then
      batch_done=1
    elif "$gate" --drv > /dev/null 2> "$tmp/eval.log"; then
      # A build-checked input gets its build in the same pass. Nothing enters `failed` here:
      # the per-input retry records a rejection, so a failed batch leaves no duplicate.
      batch_build_failed=0
      for entry in "${batch_moved[@]}"; do
        input=${entry%%:*}
        if ! build_ok "$input"; then
          batch_build_failed=1
          printf 'flake-bump-own: %s did not build; restored lock, retrying inputs individually\n' "$input" >&2
          tail -3 "$tmp/build.log" | sed 's/^/  /' >&2
          break
        fi
      done
      if [ "$batch_build_failed" -eq 0 ]; then
        moved=("${batch_moved[@]}")
        batch_done=1
      else
        restore_lock
      fi
    else
      restore_lock
      printf 'flake-bump-own: batch toplevel eval failed; restored lock, retrying inputs individually\n' >&2
    fi
  else
    restore_lock
    printf 'flake-bump-own: batch lock update failed; restored lock, retrying inputs individually\n' >&2
  fi
fi
if [ "$batch_done" -eq 0 ]; then
  update_individually
fi

if [ "${#failed[@]}" -gt 0 ]; then
  printf 'flake-bump-own: skipped:\n' >&2
  printf '  %s\n' "${failed[@]}" >&2
fi

report_opt_in() {
  if [ "${#opt_in[@]}" -gt 0 ]; then
    printf 'flake-bump-own: not bumped (opt-in):\n' >&2
    printf '  %s\n' "${opt_in[@]}" >&2
  fi
}

if [ "${#moved[@]}" -eq 0 ]; then
  echo 'flake-bump-own: no own pin moved'
  # `tack update` can still rewrite the resolver; leaving that uncommitted
  # would make every later tick skip on a dirty tree.
  if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no -- .tack)" ]; then
    die "tack rewrote .tack without moving a pin; commit it by hand"
  fi
  report_opt_in
  if [ "${#failed[@]}" -eq 0 ]; then exit 0; else exit 1; fi
fi

printf 'flake-bump-own: moved:\n'
printf '  %s\n' "${moved[@]}"
report_opt_in

if [ "$commit" -eq 0 ]; then
  git -C "$repo" diff --stat -- .tack
  echo 'flake-bump-own: .tack left uncommitted (--no-commit)'
  if [ "${#failed[@]}" -eq 0 ]; then exit 0; else exit 1; fi
fi

changed=$(git -C "$repo" status --porcelain --untracked-files=no)
# `tack update` may also refresh the managed resolver, so any file under .tack is expected.
unexpected=$(printf '%s\n' "$changed" | grep -v -E '^ M \.tack/' || true)
[ -z "$unexpected" ] || die "unexpected working-tree changes:$changed"

{
  echo '[flake] Bump own project inputs'
  echo
  echo 'Generated by tooling/scripts/flake-bump-own.sh; each input was kept only if'
  echo 'the toplevel still evaluated and any build-checked package still built.'
  echo 'Not pushed: review and push by hand.'
  echo
  printf -- '- %s\n' "${moved[@]}"
  if [ "${#failed[@]}" -gt 0 ]; then
    echo
    echo 'Skipped:'
    printf -- '- %s\n' "${failed[@]}"
  fi
} > "$tmp/message"

git -C "$repo" add .tack
git -C "$repo" commit --quiet -F "$tmp/message"
printf 'flake-bump-own: committed %s\n' "$(git -C "$repo" rev-parse --short HEAD)"

if [ "${#failed[@]}" -eq 0 ]; then exit 0; else exit 1; fi
