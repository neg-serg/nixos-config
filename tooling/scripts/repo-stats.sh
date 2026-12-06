#!/usr/bin/env bash
# Emit the README "By The Numbers" values for `just stats`.
#
# The table is hand-written (README.md "📊 Project Statistics"); no lint gate
# compares it any more — a moved file would otherwise demand a README edit on
# every commit. The numbers are decorative, and this script is the command
# that refreshes them.
#
# Usage: repo-stats.sh [repo-root]
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
REPO_ROOT="$(repo_root "$@")"
cd "$REPO_ROOT"

nix_files=$(git ls-files -- '*.nix' | wc -l)
module_files=$(git ls-files -- 'modules' | grep -c '\.nix$' || true)
domains=$(
  for dir in modules/*/; do
    [ -f "$dir/default.nix" ] && printf '%s\n' "$dir"
  done | wc -l
)
commits=$(git rev-list --count HEAD)

# The flake surface: `mkCustomPkgs` (flake/packages.nix) plus the two entries
# `default` and `pleamar-wm` from flake/per-system.nix.
packages=""
if command -v nix > /dev/null 2>&1 && command -v jq > /dev/null 2>&1; then
  packages=$(
    nix eval --json "$REPO_ROOT#packages.x86_64-linux" --apply builtins.attrNames \
      | jq length
  )
fi

printf '%-16s %s\n' \
  "Module Domains" "$domains" \
  "Nix Files" "$nix_files" \
  "Custom Packages" "$packages" \
  "Module Files" "$module_files" \
  "Total Commits" "$commits"
