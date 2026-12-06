# AGENTS usage for scripts/

Scope

- Applies to utility scripts under `scripts/`.
- Root AGENTS rules still apply.

Guidelines

- The lint gates are one stdlib-only Python package, `scripts/dev/devchecks/`, run as
  `python3 -m devchecks <gate> [--root PATH]` and covered by the pytest suite in
  `scripts/dev/tests/`. A new repo gate belongs there, with tests; a missing tool skips with a
  notice, never a crash. The remaining scripts are Bash-oriented: `#!/usr/bin/env bash`,
  `set -euo pipefail`, no nonportable bashisms unless necessary.
- Keep them non-root-friendly and configurable via flags/env vars; do not hardcode secrets or
  machine-specific paths.
- Document usage inline with short comments or help text; prefer reusing existing helpers over
  creating new binaries.
- Run shellcheck when touching scripts if available; keep behavior changes minimal and tested where
  possible.
