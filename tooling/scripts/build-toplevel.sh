#!/usr/bin/env bash
# Build trantor through the memoized, parallel evaluation
# (tooling/scripts/nixos-eval-gate.sh), then realise exactly that derivation.
# Other hosts use their direct flake attr: the canonical answer set is trantor-only.
# On a memo hit the evaluation is ~30 ms; on a miss the parallel evaluation is
# ~2.2 s (vs ~4.0 s plain). The realised output is asserted to equal the
# toplevel the gate reported, so the artifact is identical to a direct
# `rom build .#nixosConfigurations.<host>.config.system.build.toplevel`.
set -euo pipefail

repo="${1:?usage: build-toplevel.sh <repo-root> [host] [--verbose]}"
host="${2:-trantor}"

rom_args=(
  --option substituters "https://cache.nixos.org/"
  --option connect-timeout 60
  --option download-attempts 2
  --option stalled-download-timeout 600
)
case "${3:-}" in
  "") ;;
  --verbose) rom_args+=(-L -v) ;;
  *)
    printf 'usage: build-toplevel.sh <repo-root> [host] [--verbose]\n' >&2
    exit 2
    ;;
esac

if [ "$host" = trantor ] && [ -x "$repo/tooling/scripts/nixos-eval-gate.sh" ]; then
  json="$(bash "$repo/tooling/scripts/nixos-eval-gate.sh" --drv --json)"
  drv="$(jq -r '.drvPath' <<< "$json")"
  toplevel="$(jq -r '.toplevel' <<< "$json")"
  rom build "$drv^*" -- --out-link result \
    "${rom_args[@]}"

else
  toplevel=""
  rom build ".#nixosConfigurations.${host}.config.system.build.toplevel" \
    -- --out-link result \
    "${rom_args[@]}"
fi

out="$(readlink -f result)"
if [ -n "$toplevel" ] && [ "$out" != "$toplevel" ]; then
  printf 'build-toplevel: realised %s, expected %s\n' "$out" "$toplevel" >&2
  exit 1
fi
printf '%s\n' "$out"
