#!/usr/bin/env bash
# Build gate for the flake's custom/on-demand package outputs.
#
# `just check` evaluates every flake output and builds `checks.*`, but the
# `packages.<system>.*` attrs are normally realised only on first launcher use;
# a broken wrapper, pin or overlay recipe therefore surfaces at the user's
# first run. This gate builds every package attr (except `default`) or the
# named subset. It is intentionally separate from `just check`: building all
# on-demand apps (including multi-GiB payloads) is heavy, so run it after
# touching `overlays/`, `flake/packages.nix` or a package pin.
#
# Usage: check-packages.sh [--list] [--dry-run] [package...]
#   --list       print the package attr names and exit
#   --dry-run    instantiate against the current store without building
#   package...   build only these attrs; default is every non-default attr

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh disable=SC1091
. "$script_dir/lib.sh"

usage() {
  # Print the header's usage block: from `# Usage:` to the end of the comment block.
  awk '/^# Usage:/ { p = 1 } p && !/^#/ { exit } p { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

die() {
  printf 'check-packages: %s\n' "$*" >&2
  exit 1
}

list=0
dry_run=0
requested=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) list=1 ;;
    --dry-run) dry_run=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      while [ $# -gt 0 ]; do
        requested+=("$1")
        shift
      done
      break
      ;;
    -*) die "unknown argument '$1' (see --help)" ;;
    *) requested+=("$1") ;;
  esac
  shift
done

command -v jq > /dev/null 2>&1 || die "jq is not on PATH"
nix_bin="${NIX:-nix}"
command -v "$nix_bin" > /dev/null 2>&1 || die "$nix_bin is not on PATH"

repo=$(repo_root "$(cd -- "$script_dir/../.." && pwd)")
[ -d "$repo" ] || die "repository root not found: $repo"
cd "$repo"

system="${NIX_PACKAGES_SYSTEM:-x86_64-linux}"
all_names=()
while IFS= read -r name; do
  [ -n "$name" ] && all_names+=("$name")
done < <(
  "$nix_bin" eval --json ".#packages.$system" --apply builtins.attrNames \
    | jq -r '.[] | select(. != "default")' \
    | sort
)
[ "${#all_names[@]}" -gt 0 ] || die "no packages.* attrs found for $system"

if [ "$list" -eq 1 ]; then
  printf '%s\n' "${all_names[@]}"
  exit 0
fi

declare -A known=()
for name in "${all_names[@]}"; do
  known["$name"]=1
done

if [ "${#requested[@]}" -eq 0 ]; then
  requested=("${all_names[@]}")
else
  for name in "${requested[@]}"; do
    [ -n "${known[$name]:-}" ] || die "unknown package '$name' (use --list)"
  done
fi

installables=()
for name in "${requested[@]}"; do
  installables+=(".#packages.$system.$name")
done

build_args=(build --no-link --keep-going)
if [ "$dry_run" -eq 1 ]; then
  build_args+=(--dry-run)
fi
printf 'check-packages: %s%d package(s) from .#packages.%s\n' \
  "$(if [ "$dry_run" -eq 1 ]; then printf 'dry-run '; fi)" "${#installables[@]}" "$system" >&2
"$nix_bin" "${build_args[@]}" "${installables[@]}"
printf 'check-packages: %d package(s) passed\n' "${#installables[@]}" >&2
