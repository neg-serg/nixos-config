#!/usr/bin/env bash
# Shared diagnostics: `note` is the one-line message every refusal and every
# fallback prints on stderr, `debug` is the same message gated on --verbose.
# They sit apart from the modules that call them because every seam reports
# through them, and no seam should have to source another seam just to explain
# why it refused to cache. The --verbose flag itself is entry state.

note() { printf 'nixos-eval-gate: %s\n' "$*" >&2; }
debug() {
  if [ "$verbose" -eq 1 ]; then
    note "$*"
  fi
}
