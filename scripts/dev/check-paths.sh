#!/usr/bin/env bash
# Guard: two path rules over the Nix module trees.
#
# 1. No absolute `/home/<user>` paths in modules/, hosts/ or lib/. A literal
#    $HOME path makes the tree host-specific: a renamed user or a second host
#    silently points at the old home. Modules use config.lib.neg.homeDir
#    (derived from users.main); lib helpers take homeDir as an argument.
#    flake.nix (a machine-local path input) and overlays/ (no config in a
#    package function) are out of scope on purpose.
#
#    Exception: `# allow-absolute-home: <reason>` on the line, the line before
#    or the line two above it.
#
# 2. No repo-root references written as `../..` chains in modules/, hosts/ or
#    overlays/. The supported ways:
#
#      config body      config.lib.neg.path / readFile / files.<…>  (or neg.rooted)
#      top-level let    let r = neg.rooted repoRoot; in r.path / r.readFile / r.find
#      package file     `paths` (neg.rooted, injected by overlays/default.nix and
#                       filled in by neg.functions.callPkg)
#
#    Rules: no `../` in modules/, hosts/ or overlays/. `./sibling.nix` next to
#    the file stays fine — it cannot drift — and a package is reached by name
#    (`neg.functions.pkg "swayimg"`, `paths.path "files/…"`) instead of by
#    counting levels up to it.
#      - a line that must go up anyway carries `# allow-relative: <reason>` on
#        itself or on the line right before it;
#      - a file whose `../` all belong to something embedded (a build script
#        operating on the unpacked source tree) carries
#        `# allow-relative-file: <reason>` and is skipped entirely — the file is
#        listed in the output, so the exemption stays visible;
#      - comment text is stripped before matching, and a `#` inside a string is
#        not understood — such a line can hide its tail, so keep markers
#        explicit.
#
#    flake/, lib/ and tests/ are NOT scanned: that is where repo-relative
#    references are inherent (the flake referring to its own root, a test to
#    the tree it checks).
#
# Usage: check-paths.sh [repo-root]
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
REPO_ROOT="$(repo_root "$@")"

cd "$REPO_ROOT"

check_relative_paths() {
  local dir files exempt scanned found

  for dir in modules hosts overlays; do
    [[ -d "$dir" ]] || {
      echo "missing required directory: $REPO_ROOT/$dir" >&2
      return 1
    }
  done

  echo "Checking for repo-root references written as ../.. chains..."

  # One rule, one pass (regex literal — no `-v` pattern, whose escapes gawk
  # processes and mangles).
  files=$(find modules hosts overlays -name '*.nix' -type f | sort)
  scanned=$(printf '%s\n' "$files" | wc -l)

  # Files that opted out wholesale (see the header), subtracted before scanning.
  exempt=$(grep -rl 'allow-relative-file:' $files 2> /dev/null || true)
  # shellcheck disable=SC2086 # word splitting is the point: one path per file
  [[ -n "$exempt" ]] && files=$(grep -L 'allow-relative-file:' $files)
  # shellcheck disable=SC2086 # word splitting is the point: one path per file
  found=$(awk '
    FNR == 1 { prev = "" }       # a marker never leaks across files
    {
      code = $0
      sub(/#.*/, "", code)        # drop comment text
      allowed = ($0 ~ /allow-relative:/ || prev ~ /allow-relative:/)
      if (code ~ /\.\.\// && !allowed) print FILENAME ":" FNR ": " $0
      prev = $0
    }
  ' $files | sort)

  if [[ -n "$found" ]]; then
    echo "FAIL: ${scanned} files scanned, repo-root references found:" >&2
    printf '%s\n' "$found" >&2
    echo >&2
    echo "Use config.lib.neg.path/readFile/files in a config body," >&2
    echo "neg.rooted repoRoot in a top-level let, or in a package" >&2
    echo "neg.functions.pkg \"name\" / paths.path (see lib/README.md →" >&2
    echo "Which resolver, where), or" >&2
    echo "mark the line '# allow-relative: <reason>' on itself or the line" >&2
    echo "before it if it truly must go up." >&2
    return 1
  fi

  for f in $exempt; do
    echo "  exempt (allow-relative-file): $f"
  done
  echo "OK: no repo-root references as ../.. chains (${scanned} files scanned)"
}

check_absolute_home() {
  local fail=0

  # One awk pass over all the files instead of one awk per file: the per-file
  # process was the gate's whole cost (400 files spent ~0.8 s on it). FNR resets
  # the lookback state at every file, so the allow-absolute-home exception on
  # the line or the two lines above still works exactly as before.
  if ! find modules hosts lib -type f -name '*.nix' -print0 2> /dev/null \
    | xargs -0 -r awk '
      FNR == 1 {
        if (hits != "") {
          printf "%s:\n%s", file, hits > "/dev/stderr"
          found = 1
        }
        file = FILENAME
        hits = ""
        prev = ""
        prev2 = ""
      }
      { raw = $0; code = $0; sub(/#.*/, "", code)
        if (code ~ /(^|[^A-Za-z0-9._\/-])\/home\/[A-Za-z0-9._-]+/ &&
            raw !~ /allow-absolute-home/ &&
            prev !~ /allow-absolute-home/ &&
            prev2 !~ /allow-absolute-home/) {
          hits = hits FNR ":" raw "\n"
        }
        prev2 = prev
        prev = raw
      }
      END {
        if (hits != "") {
          printf "%s:\n%s", file, hits > "/dev/stderr"
          found = 1
        }
        exit found ? 1 : 0
      }
    '; then
    fail=1
  fi

  if [ "$fail" -ne 0 ]; then
    echo "Absolute home path guard: FAILED (use config.lib.neg.homeDir or pass homeDir)" >&2
    return 1
  fi
  echo "Absolute home path guard: OK"
}

# Run both rules even when the first one fails: the report must carry every
# violation, like the two gates this replaces did. The subshells re-enable
# errexit, which a plain `fn || rc=$?` call would suspend for the whole body.
set +e
(
  set -e
  check_relative_paths
)
relative=$?
(
  set -e
  check_absolute_home
)
absolute=$?
set -e
if [ "$relative" -ne 0 ] || [ "$absolute" -ne 0 ]; then
  exit 1
fi
