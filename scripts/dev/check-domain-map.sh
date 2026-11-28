#!/usr/bin/env bash
# Guard: the domain table in modules/README.md must match the tree.
#
# One domain = one directory under modules/ with a default.nix, and the list is
# derived from the tree (flake/nixos.nix `allDomains`). The README table is the
# only hand-kept copy of that list, so it rots as soon as a domain is renamed:
# this gate compares both directions — a domain with no row and a row with no
# directory — and fails on either.
#
# Usage: check-domain-map.sh [repo-root]
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
REPO_ROOT="$(repo_root "$@")"

cd "$REPO_ROOT"

readme=modules/README.md
if [ ! -f "$readme" ]; then
  echo "Domain map guard: $readme is missing" >&2
  exit 1
fi

# Rows of the `## Domains` table, one per domain: `| \`name\` | purpose |`.
mapfile -t documented < <(
  awk '
    /^## Domains[[:space:]]*$/ { in_table = 1; next }
    in_table && /^## / { exit }
    in_table && /^\| `[a-z0-9-]+`/ {
      line = $0
      sub(/^\| `/, "", line)
      sub(/`.*/, "", line)
      print line
    }
  ' "$readme" | sort
)

mapfile -t actual < <(
  for dir in modules/*/; do
    domain="${dir%/}"
    domain="${domain#modules/}"
    if [ -f "modules/$domain/default.nix" ]; then
      printf '%s\n' "$domain"
    fi
  done | sort
)

fail=0
for domain in "${actual[@]}"; do
  if ! printf '%s\n' "${documented[@]}" | grep -qx -- "$domain"; then
    echo "Domain without a README row: $domain" >&2
    fail=1
  fi
done
for domain in "${documented[@]}"; do
  if ! printf '%s\n' "${actual[@]}" | grep -qx -- "$domain"; then
    echo "README row without a domain directory: $domain" >&2
    fail=1
  fi
done

if [ "$fail" -ne 0 ]; then
  echo "Domain map guard: FAILED ($readme)" >&2
  exit 1
fi
echo "Domain map guard: OK (${#actual[@]} domains)"
