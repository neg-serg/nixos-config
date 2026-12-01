#!/usr/bin/env bash
set -euo pipefail

# Allow skipping in CI or when committing legacy upstream docs
if [[ "${SKIP_MARKDOWN_CHECK:-}" == "1" ]]; then
  exit 0
fi

# Check only git-visible files: ignored scratch (e.g. .agent/tmp/) must not
# fail the policy, while tracked and staged Markdown is still checked.
if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  echo "Markdown language policy: not a git work tree, skipping" >&2
  exit 0
fi

# Policy (hard rule, see AGENTS.md):
# - Documentation is English-only. Russian and Chinese characters are not
#   allowed in ANY Markdown file in this repo (no *.ru.md variants either).
# - Fails the commit: language violations are errors, not warnings.

shopt -s nullglob

# Allowlisted files may contain literal Cyrillic glyphs as CONTENT EXAMPLES
# (Russian keyboard-layout characters in keysym/duplicate tables, or a Cyrillic
# sample in a UTF-8 test corpus). Prose in these files is still English; no
# Russian documentation is allowed.
GLYPH_ALLOWLIST="docs/howto/hotkeys-ru-layout.md docs/howto/swayimg-hotkeys.md .agent/upstream-fix/verification.md"

# One combined scan for the whole tree instead of two grep processes per file:
# only candidates get the per-file diagnostics below. On a clean tree this is
# a single ripgrep call (~4 ms instead of ~200 ms of per-file greps).
candidates=$(git ls-files -z -- '*.md' \
  | xargs -0 -r rg --pcre2 -l '[\x{0400}-\x{04FF}]|[\x{4E00}-\x{9FFF}]' 2> /dev/null || true)

fail=0
if [ -n "$candidates" ]; then
  while IFS= read -r file; do
    [[ -L "$file" ]] && continue
    rel="${file#./}"
    case " $GLYPH_ALLOWLIST " in
      *" $rel "*) continue ;;
    esac
    kind=Cyrillic
    if LC_ALL=C.UTF-8 rg --pcre2 -q '[\x{4E00}-\x{9FFF}]' -- "$file" 2> /dev/null; then
      kind=Chinese
    fi
    echo "Markdown language policy violation: $kind found in $file" >&2
    LC_ALL=C.UTF-8 rg --pcre2 -n '[\x{0400}-\x{04FF}]|[\x{4E00}-\x{9FFF}]' -- "$file" | head -n 5 >&2 || true
    fail=1
  done <<< "$candidates"
fi

if [[ $fail -ne 0 ]]; then
  echo "Markdown language policy: FAILED (English-only docs; no Cyrillic/CJK in *.md)" >&2
  exit 1
fi

echo "Markdown language policy: OK"
