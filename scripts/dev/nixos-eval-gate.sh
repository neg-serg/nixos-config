#!/usr/bin/env bash
# Memoize the two `nix eval` answers an agent loop asks for, keyed on a hash of
# the files the evaluation actually reads.
#
# Why: `nix eval --raw .#…toplevel.drvPath` costs ~9-10 s here (2232 instantiated
# derivations, 3.1 GiB peak), while `…config.system.nixos.label` costs ~0.5-1.3 s
# because it evaluates the module tree without instantiating pkgs. Nix's own eval cache
# cannot help either way: /etc/nixos is a *dirty* worktree most of the time, so
# the eval fingerprint changes on every call and nothing is ever a hit. Both
# answers are pure functions of the tree, so they are memoized on content hashes.
#
# Tier A (default, `just eval-gate`): config.system.nixos.label, the "does the
#   configuration still evaluate" answer for fast feedback after an edit.
#   Key = SHA-256 over the EVALUATION INPUT SET only:
#     - format tag, tier, attr, `nix --version`, resolved repo root;
#     - `git rev-parse HEAD`;
#     - the input path list: `*.nix` (tracked, staged and untracked), `flake.lock`
#       and every non-Nix file a `.nix` file names literally, discovered per run
#       from `readFile|fileContents|fromJSON|pathExists|readDir|neg.path|…` call
#       sites (`files/hardware/udev/*.rules`, `files/herdr/config.toml`,
#       `secrets/*.sops.yaml`, …);
#     - `git status --porcelain=v1 -z` and `git diff HEAD --binary` restricted to
#       that path list — the content of every changed input, binary included;
#     - the content hash of untracked input files, plus the executable bit (it is
#       part of the store path Nix copies);
#     - the name listing (tracked + untracked) of every directory the `.nix`
#       corpus hands to `readDir`/`tree`/`find`/`pathExists`.
#   So editing a doc, a QML/`.plm` scene or a picture is a HIT (that content is
#   never read during evaluation), while editing any `.nix` file, `flake.lock` or
#   read-in data file is a miss.
#
# Tier B (`--drv`, before a rollout): …toplevel.drvPath. Its key is the WHOLE tree.
#   The host disables preserveFlake, so the old `self.outPath` activation is not
#   the reason here. Whole-tree keying is deliberately conservative: static input
#   discovery cannot rule out dynamic or external evaluation reads, and an
#   under-keyed cache would serve a stale drvPath. A narrower key requires an
#   evaluation dependency proof and a new key format, not just a comment change.
#
#   The tree key is built from git's own content addresses rather than a fresh
#   digest of every file, for the same reason the proof record stores blob OIDs:
#   hashing the content the caller already asked git about costs more than the
#   answer it protects. Per key section:
#     head    — `git rev-parse HEAD`;
#     index   — `git ls-files -s -z`: mode + blob OID + path for every tracked
#               path, i.e. the content address git keeps for each file, which *is*
#               the working tree content for every path status calls clean;
#     status  — `git status --porcelain=v2 -z -uall --no-renames`: the change set
#               itself (additions, deletions, type changes, stage state);
#     wtfiles/wtexec/wtids — for every path status calls dirty or untracked, in
#               status order: the path, one exec-bit character, and one blob OID
#               of its RAW bytes from a single `git hash-object --no-filters
#               --stdin-paths` run (one process per tree instead of one per file).
#               The worktree mode in porcelain v2 carries the exec bit, so a
#               mode-only change moves the key without re-reading anything;
#     wtlinks — symlinks by target text (`hash-object` would follow them);
#     wtgone  — paths the working tree no longer has.
#   `git diff HEAD --binary` is gone on purpose: its entire information content is
#   a function of (HEAD content, working-tree content), and both sides are pinned
#   above by OID, so it could only ever restate the key — while costing 45% of it
#   (measured on a 1600-path dirty tree: 71 ms of the 156 ms of v3 key material,
#   against 1 ms for `ls-files -s` and 23 ms for the whole hash-object batch).
#   Equally conservative: a blob OID moves iff the content moves, the exec bit and
#   the symlink target ride along as their own fields, and the path sets come from
#   the same `git status` the v3 key hashed verbatim. Earlier layouts remain isolated
#   by `KEY_FORMAT`; v5 additionally shares one standard answer across output modes.
#
# Tier-B evaluation shape: `--option eval-cores` alone buys nothing for
#   `nix eval --raw …drvPath` — the executor is created and shuts down with zero
#   work items, because only three call sites ever fan out (value-to-json.cc,
#   search.cc, flake-schemas.cc) and print.cc has none. Evaluation does
#   parallelise when the *expression* fans out, through Determinate's
#   undocumented two-argument `builtins.parallel` (`parallel a b` forces `a`
#   concurrently and returns `b`), so tier B now evaluates
#     cs: let c = cs.trantor
#         in builtins.parallel (map (p: p.drvPath)
#                                  c.config.environment.systemPackages)
#                               c.config.system.build.toplevel.drvPath
#   Bare `nix eval`, one warm cache, 4 interleaved runs (median / min): plain
#   shape 8.44 s / 8.35 s, this shape 3.45 s / 3.31 s = 2.4x. End to end the gate
#   goes 9.00 s / 8.74 s -> 3.72 s / 3.67 s (5 interleaved runs of each), and a
#   cache hit is now 29 ms on a clean tree and 76 ms with ~1700 dirty paths (v4
#   key, 5+ runs each; the v3 key cost 445 ms on the same dirty tree). Core count comes
#   from TIER_B_CORES below. The primop exists only in Determinate builds, so it
#   is probed once (`builtins ? parallel`) before the first tier-B evaluation and
#   the gate falls back to the plain shape when it is missing: it must never fail
#   because of a Determinate-only primop, and it must never claim the fast path.
#   Parallelism is a *forcing order*, not an input — it is not part of the cache
#   key, so both shapes share one key space and the self-test asserts the key and
#   the answer are byte-identical either way.
#
# One call, many answers: the standard tier-B evaluation returns
# {label, drvPath, toplevel, name, system} as canonical JSON at no extra cost
# (spike: label alone 0.46 s, drvPath alone 9.09 s, all five together 9.08 s).
# `--field NAME`, plain `--drv` and `--json` are only renderings of that answer;
# v5 keys all of them by the tree/config, not by the requested representation.
# Tier A stays the cheap label path; every tier-B run forces the system.
#
# Proof record: every cache write also stores `<key>.record` beside the answer —
# tier, stored selector, attr, evaluation shape, `nix --version`, HEAD, the answer,
# the timestamp, `git ls-files -s` for the tree and the exact key material the
# answer was derived from. A canonical tier-B record says `selector json` and
# retains all five fields even when the first caller requested only drvPath.
# A wrong-looking answer can therefore be re-derived by hand without guessing
# which inputs the cache believed in. `--verbose` prints it. This is the cheapest insurance against the one failure class that
#   matters here: a confident stale answer.
#
# This gate is the final architecture for eval latency, not a stopgap: a
#   spike costed an incremental eval server and rejected it — locality is zero
#   (a one-option module edit still pays the full ~9 s, and the flake source path
#   is not stable even for identical bytes). The honesty rules below are what
#   carries the design, so they are not negotiable for a faster number.
#
# Honesty rules (both tiers):
#   - a hit is the stored output of a live eval of exactly that state, so it is
#     equal to a live eval by construction; the self-test proves it per run;
#   - anything that cannot be hashed falls through to a real eval with a note on
#     stderr instead of caching: git fails, an input is unreadable or is neither a
#     regular file nor a symlink nor a directory, an untracked directory cannot be
#     listed, a changed path carries a newline (the batched `git hash-object
#     --stdin-paths` is line-based and cannot express it), or no cache directory
#     is writable;
#   - ignored files are out of both keys on purpose: the flake source copy drops
#     them, so they cannot reach evaluation.
# Known blind spot of the tier-A key: a non-Nix *content* read whose path is
# computed at eval time (a name produced by `readDir` rather than written in the
# source). Changing which files are read always moves the key, since the deciding
# `.nix` file is hashed; only the content of such an already-enumerated file could
# go unnoticed. Nothing in this tree does that today (every `readFile` target is a
# literal path, see `collect_inputs`), and the whole-tree tier-B key covers the
# case when it matters for a rollout.
#
# Usage: nixos-eval-gate.sh [--drv] [--no-cache] [--verbose] [--print-key]
#                            [--field NAME | --json] [attr]
#   --drv       tier B: evaluate the toplevel drvPath instead of the label
#   --label     tier A explicitly (the default; here so a wrapper can be explicit)
#   --no-cache  skip the cache: always run `nix eval`, store nothing
#   --verbose   print tier, key, cache entry, hit/miss/stored, and the proof
#               record on stderr
#   --print-key print the key this state hashes to and exit, without evaluating
#               and without reading or writing an entry: a key can never answer,
#               so this is a diagnostic only. The self-test uses it to compare
#               keys across tree states without paying for an evaluation each.
#   --field NAME  tier B only: print one of label, drvPath, toplevel, name,
#                 system from the single evaluation that returns the whole set
#   --json      tier B only: print that whole set as JSON
#   attr        override the attribute evaluated by the selected tier
#
# Env: XDG_CACHE_HOME selects the cache root (~/.cache); EVAL_GATE_CACHE_DIR
# overrides it wholesale (the self-test uses that to stay hermetic). When neither
# is writable the repo-local `.agent/tmp-nix-cache` scratch dir is used, the same
# fallback `just update` has; with nothing writable the gate just does not cache.
# NIX overrides the `nix` binary (the self-test wraps it to exercise the missing
# primop); EVAL_GATE_PARALLEL=off forces tier B's plain shape, i.e. the same
# command and key with no `builtins.parallel` fan-out.
#
# Exit status: `nix eval`'s on a miss, 0 on a hit, 2 on a usage error.
#
set -euo pipefail

# The gate's body lives in eval-gate/: one file per seam of the cache key and
# the evaluation, sourced into this shell so they share its state. The order is
# fixed: lib.sh first (unchanged), then the shared diagnostics, then the two key
# builders, the cache, and the evaluation.
_gate_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$_gate_dir/lib.sh"
. "$_gate_dir/eval-gate/common.sh"
. "$_gate_dir/eval-gate/inputs.sh"
. "$_gate_dir/eval-gate/tree.sh"
. "$_gate_dir/eval-gate/cache.sh"
. "$_gate_dir/eval-gate/eval.sh"

TIER_A_ATTR='nixosConfigurations.trantor.config.system.nixos.label'
TIER_B_ATTR='nixosConfigurations.trantor.config.system.build.toplevel.drvPath'

usage() {
  # Print the header's usage block: from `# Usage:` to the end of the comment block.
  awk '/^# Usage:/ { p = 1 } p && !/^#/ { exit } p { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

tier=a # default: the fast feedback tier; `--drv` selects tier B
no_cache=0
verbose=0
print_key=0
attr=""
field=""
json_out=0
while [ $# -gt 0 ]; do
  case "$1" in
    --drv) tier=b ;;
    --label) tier=a ;;
    --no-cache) no_cache=1 ;;
    --print-key) print_key=1 ;;
    --verbose | -v) verbose=1 ;;
    --json) json_out=1 ;;
    --field)
      shift
      if [ $# -eq 0 ]; then
        echo "nixos-eval-gate: --field needs a name" >&2
        exit 2
      fi
      field="$1"
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      echo "nixos-eval-gate: unknown flag: $1" >&2
      usage >&2
      exit 2
      ;;
    *) attr="$1" ;;
  esac
  shift
done
if [ -z "$attr" ]; then
  if [ "$tier" = b ]; then attr="$TIER_B_ATTR"; else attr="$TIER_A_ATTR"; fi
fi

# The key format tag: in the key material (so entries from two formats can never
# collide) and in the proof record (so a stored answer says which layout its key
# was built from). Tier A's material is unchanged and stays v3. Tier B v5 stores
# the standard five-field answer set once, independently of its representation.
canonical=0
if [ "$tier" = b ]; then
  KEY_FORMAT=v5
  if [ "$attr" = "$TIER_B_ATTR" ]; then canonical=1; fi
else
  KEY_FORMAT=v3
fi

# What the caller wants: `attr` (the tier's own attribute), one named field of
# the tier-B answer set, or the whole set as JSON. For the standard tier-B attr
# this selects only the rendering; v5 caches the same canonical JSON for all.
selector=attr
if [ "$json_out" -eq 1 ] && [ -n "$field" ]; then
  echo "nixos-eval-gate: --json and --field are mutually exclusive" >&2
  exit 2
fi
if [ "$json_out" -eq 1 ] || [ -n "$field" ]; then
  if [ "$tier" != b ]; then
    echo "nixos-eval-gate: --field/--json need --drv (tier A answers the label only)" >&2
    exit 2
  fi
  if [ "$attr" != "$TIER_B_ATTR" ]; then
    echo "nixos-eval-gate: --field/--json name the fields of the standard tier-B answer set, so they cannot be combined with a custom attr" >&2
    exit 2
  fi
  if [ "$json_out" -eq 1 ]; then
    selector=json
  else
    case "$field" in
      label | drvPath | toplevel | name | system) selector="field:$field" ;;
      *)
        echo "nixos-eval-gate: unknown --field: $field (label, drvPath, toplevel, name, system)" >&2
        exit 2
        ;;
    esac
  fi
fi

if [ "$canonical" -eq 1 ] && ! command -v jq > /dev/null 2>&1; then
  echo "nixos-eval-gate: jq is required for the canonical tier-B answer set" >&2
  exit 1
fi

# The evaluator, overridable so the self-test can wrap it (a wrapper that answers
# `false` to the primop probe is the only way to exercise the fallback path).
NIX="${NIX:-nix}"

# Resolve the repo from this script's location, not from the caller's cwd:
# the agent rollout unit runs with WorkingDirectory=/, where `git rev-parse`
# finds no repository and the old fallback used to evaluate `/` instead.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT_REAL="$(cd "$REPO_ROOT" && pwd -P)"

cache_dir=""
if [ "$no_cache" -eq 0 ]; then
  cache_dir="$(resolve_cache_dir)" || cache_dir=""
fi

# The scratch files exist for a key computation only, cached or not (`--print-key`
# hashes a state without touching an entry), so the trap is unconditional.
trap 'if [ -n "${material_file:-}" ]; then rm -f "$material_file"; fi
if [ -n "${b_status_file:-}" ]; then rm -f "$b_status_file"; fi
if [ -n "${b_oid_file:-}" ]; then rm -f "$b_oid_file"; fi
if [ -n "${b_version_file:-}" ]; then rm -f "$b_version_file"; fi' EXIT

if [ "$print_key" -eq 1 ]; then
  # A key can never answer anything, so printing it cannot serve a stale value:
  # this path reads no entry and writes none. It is how the self-test compares
  # keys across tree states without paying for an evaluation in every state.
  if compute_key; then
    printf '%s\n' "$key"
    exit 0
  fi
  note "the key cannot be computed for this state"
  exit 1
fi

if [ -n "$cache_dir" ]; then
  if compute_key; then
    debug "tier=$tier attr=$attr selector=$selector key=$key"
    entry="$cache_dir/$key"
    if [ -f "$entry" ]; then
      value=""
      value="$(< "$entry")"
      if [ "$canonical" -eq 1 ]; then
        if ! canonical_valid "$value"; then
          note "ignoring malformed canonical cache entry $entry"
          value=""
        fi
      elif [ "$selector" = json ]; then
        # A JSON answer spans lines, so the newline check below cannot apply; the
        # write is atomic, so a shape check is enough to reject a mangled file.
        case "$value" in
          '{'*'}') : ;;
          *)
            note "ignoring malformed cache entry $entry"
            value=""
            ;;
        esac
      else
        # $(< file) strips the trailing newline; an embedded one means a corrupt
        # write (the write is atomic, so this should not happen).
        case "$value" in
          '' | *$'\n'*)
            note "ignoring malformed cache entry $entry"
            value=""
            ;;
        esac
      fi
      if [ -n "$value" ]; then
        debug "hit $entry"
        show_record
        render_answer "$value"
        exit 0
      fi
    fi
    debug "miss $entry"
  else
    note "the input set cannot be hashed; running a live eval and caching nothing"
    key=""
  fi
else
  debug "cache disabled"
fi

if [ "$tier" = b ]; then
  # Probe in this shell, not inside $(live_eval)'s subshell: the proof record has
  # to report the shape the answer really came from.
  detect_parallel
fi

if ! value="$(live_eval)"; then
  note "nix eval failed"
  exit 1
fi
if [ "$canonical" -eq 1 ] && ! canonical_valid "$value"; then
  note "nix eval returned a malformed canonical answer set"
  exit 1
fi

# Atomic write: a temp file in the same directory, renamed over the entry, so a
# concurrent reader sees either the whole value or no entry at all.
if [ -n "$key" ] && [ -n "$cache_dir" ] && [ -n "$value" ]; then
  tmp="$cache_dir/.$key.$$"
  if printf '%s\n' "$value" > "$tmp" 2> /dev/null && mv -f "$tmp" "$cache_dir/$key" 2> /dev/null; then
    debug "stored $cache_dir/$key"
    write_record "$value"
    show_record
  else
    rm -f "$tmp" 2> /dev/null || true
    note "could not write the cache entry in $cache_dir"
  fi
fi

render_answer "$value"
