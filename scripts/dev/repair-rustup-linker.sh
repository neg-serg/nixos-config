#!/usr/bin/env bash
# Repair the `ld.lld` wrappers inside the rustup toolchains.
#
# nixpkgs' rustup writes `~/.rustup/toolchains/*/lib/rustlib/*/bin/gcc-ld/ld.lld` as
# a small script that execs `/nix/store/<rustup>/nix-support/ld-wrapper.sh`. That
# store path belongs to the generation that installed the toolchain: after a switch
# the path changes, `nix-collect-garbage` removes the old one, and every rustup build
# then fails while cargo reports only "linking with `cc` failed" — the real line hides
# in the linker note:
#
#   ld.lld: line 5: /nix/store/<old>-rustup-1.29.3/nix-support/ld-wrapper.sh: No such file or directory
#   collect2: error: ld returned 127 exit status
#
# Rewrite every wrapper to resolve the *current* rustup at run time (`command -v`,
# falling back to `/run/current-system/sw/bin/rustup`) while keeping the wrapper's own
# `gcc-ld-unwrapped/ld.lld` as PROG. Idempotent: a wrapper that already resolves at
# run time is left alone. Run it after a switch when a rustup build starts failing
# this way; the CI runner that shares this `~/.rustup` needs it too.
#
# Usage: scripts/dev/repair-rustup-linker.sh [rustup-home]
set -euo pipefail

rustup_home=${1:-${RUSTUP_HOME:-$HOME/.local/share/rustup}}
[ -d "$rustup_home/toolchains" ] || {
  echo "repair-rustup-linker: no toolchains under $rustup_home" >&2
  exit 1
}

repaired=0
skipped=0
for wrapper in "$rustup_home"/toolchains/*/lib/rustlib/*/bin/gcc-ld/ld.lld; do
  [ -f "$wrapper" ] || continue

  prog=$(sed -n 's/^export PROG="\(.*\)"$/\1/p' "$wrapper" | head -1)
  if [ -z "$prog" ]; then
    echo "repair-rustup-linker: no PROG in $wrapper, left alone" >&2
    continue
  fi

  cat > "$wrapper" << EOF
#!/usr/bin/env bash
set -eu -o pipefail +o posix
shopt -s nullglob

# Rewritten by scripts/dev/repair-rustup-linker.sh: nixpkgs' rustup points this at
# the store path of the rustup that installed the toolchain, which does not survive a
# generation switch plus GC. Resolve the live one instead.
export PROG="$prog"
rustup_bin=\$(command -v rustup 2>/dev/null || true)
if [ -z "\$rustup_bin" ] || [ ! -x "\$rustup_bin" ]; then
    rustup_bin=/run/current-system/sw/bin/rustup
fi
rustup_root=\$(dirname "\$(dirname "\$(readlink -f "\$rustup_bin")")")
exec "\$rustup_root/nix-support/ld-wrapper.sh" "\$@"
EOF
  chmod 0755 "$wrapper"
  echo "repair-rustup-linker: rewrote $wrapper"
  repaired=$((repaired + 1))
done

echo "repair-rustup-linker: $repaired wrapper(s) rewritten"
