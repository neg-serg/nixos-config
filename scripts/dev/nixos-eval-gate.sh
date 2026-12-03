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

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

TIER_A_ATTR='nixosConfigurations.trantor.config.system.nixos.label'
TIER_B_ATTR='nixosConfigurations.trantor.config.system.build.toplevel.drvPath'
# Call sites whose string arguments can pull a file or a directory into evaluation.
INPUT_CALL_RE='readFile|fileContents|fromJSON|fromTOML|readDir|pathExists|neg\.path|neg\.rooted|readFileType'
# Tier-B fan-out width. Only set when the expression itself fans out through
# `builtins.parallel`; `eval-cores` alone does nothing for `nix eval --raw`.
# Spike measurements on one warm cache (9.7 s single-core): 4 = 4.01 s,
# 8 = 4.03 s, 16 = 3.86 s, `auto` (= 32 here) worse than every explicit number.
TIER_B_CORES=16
# The five answers one tier-B evaluation returns together. `outPath` is
# deliberately not a field name: an attrset carrying `outPath` is printed by Nix
# as that path alone (the derivation shortcut in print.cc), which would silently
# turn `--json` into a single string.
TIER_B_FIELDS='{ label = c.config.system.nixos.label; drvPath = c.config.system.build.toplevel.drvPath; toplevel = c.config.system.build.toplevel.outPath; name = c.config.system.build.toplevel.name; system = c.pkgs.stdenv.hostPlatform.system; }'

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

note() { printf 'nixos-eval-gate: %s\n' "$*" >&2; }
debug() {
  if [ "$verbose" -eq 1 ]; then
    note "$*"
  fi
}

canonical_valid() {
  printf '%s\n' "$1" | jq -e '
    def text:
      if type == "string" then
        (length > 0) and (((contains("\n") or contains("\r"))) | not)
      else false end;
    def store_path:
      if type == "string" then text and startswith("/nix/store/")
      else false end;
    (.label | text) and
    (.drvPath | store_path) and
    (.toplevel | store_path) and
    (.name | text) and
    (.system | text)
  ' > /dev/null 2>&1
}

render_answer() {
  local answer="$1"
  if [ "$canonical" -eq 0 ]; then
    printf '%s\n' "$answer"
    return
  fi
  case "$selector" in
    json) printf '%s\n' "$answer" | jq -c . ;;
    field:*) printf '%s\n' "$answer" | jq -r ".${selector#field:}" ;;
    *) printf '%s\n' "$answer" | jq -r .drvPath ;;
  esac
}

# The evaluator, overridable so the self-test can wrap it (a wrapper that answers
# `false` to the primop probe is the only way to exercise the fallback path).
NIX="${NIX:-nix}"

# ── the tier-B evaluation shape ─────────────────────────────────────────────
# Determinate ships a two-argument `builtins.parallel a b`: it forces `a` with
# the eval executor and returns `b`, so it is a forcing hint, not a value. Stock
# and patched upstream Nix have no such primop, so probe once, lazily — a cache
# hit never pays for the probe — and treat absent, `false` or an erroring probe
# alike: the plain shape, announced on --verbose, never an error.
parallel=""
detect_parallel() {
  local probe
  if [ -n "$parallel" ]; then
    return 0
  fi
  parallel=no
  case "${EVAL_GATE_PARALLEL:-auto}" in
    off)
      debug "tier B: plain shape (EVAL_GATE_PARALLEL=off)"
      return 0
      ;;
    auto | '') : ;;
    *) note "ignoring EVAL_GATE_PARALLEL=$EVAL_GATE_PARALLEL (auto|off)" ;;
  esac
  probe="$("$NIX" eval --expr 'builtins ? parallel' 2> /dev/null || true)"
  if [ "$probe" = true ]; then
    parallel=yes
  else
    debug "tier B: plain shape (builtins.parallel not available; eval-cores alone is a no-op for print.cc)"
  fi
}

# Split the tier-B attr into the configuration name and the rest of its path;
# non-zero when the attr is not under `nixosConfigurations.<host>.`, i.e. when
# there is no configuration to fan out from. Leaves $HOST and $REST set.
HOST=""
REST=""
split_attr() {
  HOST=""
  REST=""
  case "$attr" in
    nixosConfigurations.?*.*) : ;;
    *) return 1 ;;
  esac
  HOST="${attr#nixosConfigurations.}"
  HOST="${HOST%%.*}"
  REST="${attr#nixosConfigurations."$HOST".}"
  [ -n "$HOST" ] && [ -n "$REST" ]
}

# The `--apply` expression for tier B. $1 = parallel | plain. The parallel form
# forces every systemPackages drvPath (the fan-out `eval-cores` needs) and then
# returns the answer unchanged; the plain form is the same expression minus the
# fan-out, i.e. one single-threaded evaluation of the same value.
tier_b_expr() {
  local answer
  split_attr || return 1
  if [ "$canonical" -eq 1 ]; then
    answer="($TIER_B_FIELDS)"
  else
    answer="c.$REST"
  fi
  if [ "$1" = parallel ]; then
    printf 'cs: let c = cs.%s; in builtins.parallel (map (p: p.drvPath) c.config.environment.systemPackages) %s' \
      "$HOST" "$answer"
  else
    printf 'cs: let c = cs.%s; in %s' "$HOST" "$answer"
  fi
}

# Resolve the repo from this script's location, not from the caller's cwd:
# the agent rollout unit runs with WorkingDirectory=/, where `git rev-parse`
# finds no repository and the old fallback used to evaluate `/` instead.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROOT_REAL="$(cd "$REPO_ROOT" && pwd -P)"

# The cache root: EVAL_GATE_CACHE_DIR (self-test) wins, then the documented XDG
# location, then the repo-local scratch cache for sandboxes where $HOME is not
# writable. Nothing writable at all means no caching, not a failure.
resolve_cache_dir() {
  local explicit="${EVAL_GATE_CACHE_DIR:-}"
  local primary="${XDG_CACHE_HOME:-$HOME/.cache}/nixos-eval-gate"
  local fallback="$ROOT_REAL/.agent/tmp-nix-cache/nixos-eval-gate"
  local candidate

  for candidate in ${explicit:+"$explicit"} "$primary" "$fallback"; do
    if mkdir -p "$candidate" 2> /dev/null && [ -w "$candidate" ]; then
      # The repo-local fallback is by design in a sandbox: say it only when asked,
      # so the fast path stays quiet enough for an agent loop.
      if [ "$candidate" != "$primary" ] && [ -z "$explicit" ]; then
        debug "using repo-local cache at $candidate"
      fi
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  [ -z "$explicit" ] || note "cannot write $explicit"
  note "no writable cache directory; not caching"
  return 1
}

# ── tier A: the evaluation input set ────────────────────────────────────────
in_paths=()
in_dirs=()

# Join $1 and $2 into a normalized repo-relative path and leave it in $NORM:
# fold `.`, `..` and repeated slashes. Pure bash with no command substitution —
# the literal scan below runs thousands of times and a fork each would cost more
# than the eval tier A is meant to save. A path escaping the repo leaves "".
NORM=""
normpath() {
  local -a out=()
  local IFS=/ part n
  NORM=""
  for part in $1/$2; do
    case "$part" in
      '' | '.') continue ;;
      '..')
        n=${#out[@]}
        if [ "$n" -eq 0 ]; then
          return 0
        fi
        unset "out[$((n - 1))]"
        ;;
      *) out+=("$part") ;;
    esac
  done
  NORM="${out[*]}"
}

# Record one candidate path: a file/symlink whose content matters, a directory
# whose listing matters, or nothing (outside the tree, or not present at all).
add_input() {
  if [ -z "$1" ]; then
    return 0
  fi
  case "$1" in
    /*) return 0 ;; # absolute: a store path or an out-of-tree file, not an input
  esac
  if [ -n "${input_seen[$1]:-}" ]; then
    return 0
  fi
  if [ -L "$ROOT_REAL/$1" ] || [ -f "$ROOT_REAL/$1" ]; then
    input_seen[$1]=1
    in_paths+=("$1")
  elif [ -d "$ROOT_REAL/$1" ]; then
    input_seen[$1]=1
    in_dirs+=("$1")
  fi
  return 0
}

# Fill in_paths/in_dirs from the `.nix` corpus. Non-zero when the set cannot be
# trusted, and the caller then refuses to cache instead of guessing.
collect_inputs() {
  local file tok base

  declare -gA input_seen=()

  # Every double-quoted literal on a call line, as `file<TAB>literal`: one
  # `git grep` and one awk pass, so the per-literal work below stays fork-free.
  while IFS=$'\t' read -r file tok; do
    case "$tok" in
      '' | *'$'* | *' '*) continue ;; # computed or prose, not a literal path
    esac
    case "$tok" in
      */* | *.*) : ;;
      *) continue ;;
    esac
    add_input "$tok"
    base="${file%/*}"
    if [ "$base" != "$file" ]; then
      normpath "$base" "$tok"
      add_input "$NORM"
    fi
  done < <(
    git -C "$REPO_ROOT" grep -n -E "$INPUT_CALL_RE" -- '*.nix' \
      | awk '
          {
            line = $0
            file = ""
            if (match(line, /^[^:]*:[0-9]+:/)) {
              file = substr(line, 1, index(line, ":") - 1)
              line = substr(line, RLENGTH + 1)
            }
            while (match(line, /"[^"]*"/)) {
              lit = substr(line, RSTART + 1, RLENGTH - 2)
              if (length(lit) >= 2 && length(lit) <= 200) printf "%s\t%s\n", file, lit
              line = substr(line, RSTART + RLENGTH)
            }
          }'
  ) || return 1

  # Every discovered input must be hashable; anything else is a refusal, not a
  # silently smaller input set.
  for file in ${in_paths[@]+"${in_paths[@]}"}; do
    if [ -f "$ROOT_REAL/$file" ] && [ ! -r "$ROOT_REAL/$file" ]; then
      note "cannot hash evaluation input ($file is not readable)"
      return 1
    fi
  done
  return 0
}

# Emit the tier-A key material: the content of the input set, and nothing else.
key_material_a() {
  local -a spec=(':(glob)*.nix' ':(glob)**/*.nix' 'flake.lock')
  local path sum

  collect_inputs || return 1
  spec+=(${in_paths[@]+"${in_paths[@]}"})
  debug "input set: ${#in_paths[@]} file(s), ${#in_dirs[@]} directory reference(s)"

  printf 'format\0%s\0' "$KEY_FORMAT"
  printf 'tier\0a\0'
  printf 'attr\0%s\0' "$attr"
  printf 'selector\0%s\0' "$selector"
  printf 'nix\0%s\0' "$("$NIX" --version)"
  printf 'root\0%s\0' "$ROOT_REAL"

  printf 'head\0'
  git -C "$REPO_ROOT" rev-parse HEAD || return 1
  printf '\0'

  # The path list itself: adding, removing or renaming an input moves the key.
  printf 'paths\0'
  git -C "$REPO_ROOT" ls-files --cached --others --exclude-standard -z -- "${spec[@]}" \
    | sort -z || return 1
  printf '\0'

  # Directory references are read by name (`readDir`), so their listing is an
  # input even where the files inside only matter at build time.
  printf 'dirs\0'
  printf '%s\0' ${in_dirs[@]+"${in_dirs[@]}"}
  if [ "${#in_dirs[@]}" -gt 0 ]; then
    git -C "$REPO_ROOT" ls-files --cached --others --exclude-standard -z -- "${in_dirs[@]}" \
      | sort -z || return 1
  fi
  printf '\0'

  printf 'status\0'
  git -C "$REPO_ROOT" status --porcelain=v1 -z -- "${spec[@]}" | sort -z || return 1
  printf '\0'

  # Content of every changed input, binary blobs included: without --binary two
  # different images both read "Binary files differ" and would collide the key.
  printf 'diff\0'
  git -C "$REPO_ROOT" diff HEAD --binary --no-color --no-ext-diff --no-textconv \
    --src-prefix=a/ --dst-prefix=b/ -- "${spec[@]}" || return 1
  printf '\0'

  # Untracked inputs are in no diff, so hash their content directly.
  printf 'untracked\0'
  while IFS= read -r -d '' path; do
    if [ -L "$ROOT_REAL/$path" ]; then
      sum="link:$(readlink -- "$ROOT_REAL/$path")" || sum=""
    elif [ -f "$ROOT_REAL/$path" ]; then
      if [ -x "$ROOT_REAL/$path" ]; then
        sum="x:$(sha256sum -- "$ROOT_REAL/$path")" || sum=""
      else
        sum="-:$(sha256sum -- "$ROOT_REAL/$path")" || sum=""
      fi
    else
      note "cannot hash evaluation input ($path is not a regular file or symlink)"
      return 1
    fi
    if [ -z "$sum" ]; then
      note "cannot hash evaluation input ($path is not readable)"
      return 1
    fi
    printf '%s\0%s\0' "$path" "$sum"
  done < <(git -C "$REPO_ROOT" ls-files --others --exclude-standard -z -- "${spec[@]}") || return 1
  printf '\0'

  printf 'end\0'
  return 0
}

# ── tier B: the whole tree ──────────────────────────────────────────────────
# Trantor disables preserveFlake, so its activation no longer embeds self.outPath.
# The broad key remains a conservative guard against dynamic or external
# evaluation inputs until a dependency proof supports narrowing. The identity of
# that content is git's (blob OIDs), not a fresh digest per file — see the header
# for the section layout, and for why `git diff --binary` adds nothing over the
# OIDs it has replaced.
key_material_b() {
  local entry tag mode path rest target ver ver_pid
  local -a batch=() mask=() links=() lrec=() gone=() oids=()

  # `nix --version` costs ~11 ms on its own and depends on nothing below, so it
  # runs while the tree is being walked; its section is emitted last, when the
  # probe has certainly finished. A cache hit pays for neither.
  "$NIX" --version > "$b_version_file" 2> /dev/null &
  ver_pid=$!

  printf 'format\0%s\0' "$KEY_FORMAT"
  printf 'tier\0b\0'
  printf 'attr\0%s\0' "$attr"
  if [ "$canonical" -eq 1 ]; then
    printf 'selector\0canonical\0'
  else
    printf 'selector\0%s\0' "$selector"
  fi
  printf 'root\0%s\0' "$ROOT_REAL"

  printf 'head\0'
  git -C "$REPO_ROOT" rev-parse HEAD || return 1
  printf '\0'

  # The content address git keeps for every tracked path: mode, blob OID, path.
  printf 'index\0'
  git -C "$REPO_ROOT" ls-files -s -z || return 1
  printf '\0'

  # The change set itself. `--no-renames` keeps the record format to one shape
  # (a rename shows up as a delete plus an add, which is the same tree); porcelain
  # v2 is used for the worktree mode in field 6, which carries the exec bit.
  printf 'status\0'
  git -C "$REPO_ROOT" status --porcelain=v2 -z --untracked-files=all --no-renames \
    > "$b_status_file" || return 1
  cat -- "$b_status_file"
  printf '\0'

  # One pass over the change set, collecting the working-tree identity of every
  # path that is not clean. No file is read here: the mode comes from git, and
  # only untracked entries need a stat to tell a symlink from a file.
  while IFS= read -r -d '' entry; do
    tag="${entry:0:1}"
    case "$tag" in
      '?')
        path="${entry:2}"
        case "$path" in
          *$'\n'*)
            note "cannot hash changed path (it contains a newline)"
            return 1
            ;;
        esac
        if [ -L "$ROOT_REAL/$path" ]; then
          links+=("$path")
        elif [ -f "$ROOT_REAL/$path" ]; then
          batch+=("$path")
          if [ -x "$ROOT_REAL/$path" ]; then mask+=('x'); else mask+=('-'); fi
        else
          note "cannot hash untracked entry ($path is not a regular file or symlink)"
          return 1
        fi
        ;;
      '1' | 'u')
        # 1 XY sub mH mI mW hH hI path / u XY sub m1 m2 m3 mW h1 h2 h3 path:
        # the fields before the object names are fixed width, so mW is at 24:30
        # and everything after it is space-separated with the path last.
        mode="${entry:24:6}"
        rest="${entry:31}"
        rest="${rest#* }"                               # h1
        rest="${rest#* }"                               # h2
        if [ "$tag" = 'u' ]; then rest="${rest#* }"; fi # h3
        path="$rest"
        case "$mode" in
          000000) gone+=("$path") ;;
          120000) links+=("$path") ;;
          100644 | 100755)
            batch+=("$path")
            if [ "$mode" = 100755 ]; then mask+=('x'); else mask+=('-'); fi
            ;;
          *)
            note "cannot hash changed path ($path has working-tree mode $mode)"
            return 1
            ;;
        esac
        ;;
      '!') : ;; # ignored: the store copy drops those, so they are not inputs
      *)
        note "unexpected git status record (${entry:0:16}…)"
        return 1
        ;;
    esac
  done < "$b_status_file"

  # One process for the whole tree instead of one per file: --stdin-paths reads
  # the path list, --no-filters hashes the RAW bytes (the store copy is raw, so a
  # CRLF-only edit must still move the key), and the OIDs come back in input
  # order, which is what the positional sections below rely on.
  if [ "${#batch[@]}" -gt 0 ]; then
    printf '%s\n' "${batch[@]}" \
      | git -C "$REPO_ROOT" hash-object --no-filters --stdin-paths > "$b_oid_file" || {
      note "cannot hash the working tree (git hash-object failed)"
      return 1
    }
    mapfile -t oids < "$b_oid_file" || return 1
    if [ "${#oids[@]}" -ne "${#batch[@]}" ]; then
      note "cannot hash the working tree (${#oids[@]} identities for ${#batch[@]} paths)"
      return 1
    fi
  fi

  # wtfiles / wtexec / wtids are parallel and in the same order: path, one
  # exec-bit character, blob OID of the raw bytes.
  printf 'wtfiles\0'
  printf '%s\0' ${batch[@]+"${batch[@]}"}
  printf '\0'
  printf 'wtexec\0'
  printf '%s' ${mask[@]+"${mask[@]}"}
  printf '\0'
  printf 'wtids\0'
  if [ -s "$b_oid_file" ]; then cat -- "$b_oid_file"; fi
  printf '\0'

  printf 'wtlinks\0'
  for path in ${links[@]+"${links[@]}"}; do
    target="$(readlink -- "$ROOT_REAL/$path")" || {
      note "cannot hash changed path ($path is not readable)"
      return 1
    }
    lrec+=("$path" "$target")
  done
  printf '%s\0' ${lrec[@]+"${lrec[@]}"}
  printf '\0'

  printf 'wtgone\0'
  printf '%s\0' ${gone[@]+"${gone[@]}"}
  printf '\0'

  wait "$ver_pid" || {
    note "cannot read the evaluator version ($NIX --version failed)"
    return 1
  }
  ver="$(< "$b_version_file")"
  if [ -z "$ver" ]; then
    note "cannot read the evaluator version ($NIX --version printed nothing)"
    return 1
  fi
  printf 'nix\0%s\0' "$ver"

  printf 'end\0'
  return 0
}

# Hashes the key material and keeps it in $material_file: the proof record stores
# those exact bytes, so a cached answer can be re-derived without guessing which
# inputs the cache believed in. Tier B also needs two scratch files — the raw
# status listing (parsed once, hashed once) and the batch of blob OIDs — so that
# neither the change set nor the file contents are computed twice.
# The names are created here, not inside compute_key, because a command
# substitution would hide them from the EXIT trap (and from the proof record).
material_file=""
b_status_file=""
b_oid_file=""
b_version_file=""
key_scratch() {
  if [ -n "$material_file" ]; then
    return 0
  fi
  material_file="$(mktemp "${TMPDIR:-/tmp}/nixos-eval-gate.XXXXXXXX")" || return 1
  if [ "$tier" = b ]; then
    b_status_file="$(mktemp "${TMPDIR:-/tmp}/nixos-eval-gate.XXXXXXXX")" || return 1
    b_oid_file="$(mktemp "${TMPDIR:-/tmp}/nixos-eval-gate.XXXXXXXX")" || return 1
    b_version_file="$(mktemp "${TMPDIR:-/tmp}/nixos-eval-gate.XXXXXXXX")" || return 1
  fi
}

# Leave the key in $key (no subshell: key_scratch has to run in this shell).
key=""
compute_key() {
  local sum
  key_scratch || return 1
  if [ "$tier" = b ]; then
    key_material_b > "$material_file" || return 1
  else
    key_material_a > "$material_file" || return 1
  fi
  sum="$(sha256sum < "$material_file")" || return 1
  key="${sum%% *}"
}

# The live evaluation. Tier A is unchanged: one `--raw` of the label. Standard
# tier B always evaluates the canonical JSON answer set, with the fan-out shape
# when available and the equivalent plain `--apply` otherwise. A custom tier-B
# attr keeps the previous direct `--raw` fallback; the primop is never required.
live_eval() {
  local expr qualifier
  if [ "$tier" = b ]; then
    detect_parallel
    qualifier=--raw
    if [ "$canonical" -eq 1 ]; then qualifier=--json; fi
    if [ "$parallel" = yes ] && expr="$(tier_b_expr parallel)"; then
      debug "tier B: parallel shape (eval-cores=$TIER_B_CORES, answer=$selector)"
      (cd "$ROOT_REAL" && "$NIX" eval "$qualifier" --option eval-cores "$TIER_B_CORES" \
        --apply "$expr" .#nixosConfigurations)
      return
    fi
    if [ "$canonical" -eq 0 ]; then
      (cd "$ROOT_REAL" && "$NIX" eval --raw ".#$attr")
      return
    fi
    if expr="$(tier_b_expr plain)"; then
      debug "tier B: plain shape, one evaluation of the canonical answer set"
      (cd "$ROOT_REAL" && "$NIX" eval --json --apply "$expr" .#nixosConfigurations)
      return
    fi
    note "cannot build the answer-set expression for $attr"
    return 1
  fi
  (cd "$ROOT_REAL" && "$NIX" eval --raw ".#$attr")
}

# The proof record beside the answer: what the cache believed in. Cheap (one
# `rev-parse`, one `ls-files -s`), written only on a miss. The file OIDs are
# git's own content hashes rather than sha256: a sha256sum per file would fork
# once per file and cost more than the evaluation the gate exists to save — and
# the key is built from those same OIDs, so the record and the key cannot
# disagree about what a file was. The material below carries, section by section,
# the head commit, the index identity of every tracked path, the change set, and
# the blob OIDs of everything the working tree changed.
write_record() {
  local answer="$1" tmp="$cache_dir/.$key.record.$$" stored_selector="$selector"
  if [ "$canonical" -eq 1 ]; then stored_selector=json; fi
  {
    printf '# nixos-eval-gate proof record: what this cache entry believed in.\n'
    printf 'key %s\n' "$key"
    printf 'key_format %s\n' "$KEY_FORMAT"
    printf 'tier %s\n' "$tier"
    printf 'selector %s\n' "$stored_selector"
    printf 'attr %s\n' "$attr"
    printf 'shape %s\n' "$(if [ "$tier" = b ] && [ "$parallel" = yes ]; then printf parallel; else printf plain; fi)"
    printf 'evaluator %s\n' "$("$NIX" --version)"
    printf 'head %s\n' "$(git -C "$REPO_ROOT" rev-parse HEAD 2> /dev/null || printf 'unknown')"
    printf 'answer %s\n' "$answer"
    printf 'stored_at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '# tracked files (git ls-files -s: mode, blob OID, path) — a superset\n'
    printf '# of the tier-A input set; the deciding inputs are the material below.\n'
    git -C "$REPO_ROOT" ls-files -s || printf 'unavailable\n'
    printf '# key material: the exact bytes the answer key was hashed from.\n'
    cat "$material_file" 2> /dev/null || printf 'unavailable\n'
  } > "$tmp" 2> /dev/null || {
    rm -f "$tmp" 2> /dev/null || true
    note "could not write the proof record in $cache_dir"
    return 0
  }
  mv -f "$tmp" "$cache_dir/$key.record" 2> /dev/null || {
    rm -f "$tmp" 2> /dev/null || true
    note "could not write the proof record in $cache_dir"
    return 0
  }
  debug "record $cache_dir/$key.record"
}

# The record's header only: the file list can be thousands of lines, so --verbose
# prints the part a human reads and points at the rest.
show_record() {
  if [ "$verbose" -eq 0 ]; then
    return 0
  fi
  if [ -f "$cache_dir/$key.record" ]; then
    sed -n '1,10p' "$cache_dir/$key.record" >&2
    note "proof record: the rest is in $cache_dir/$key.record"
  fi
}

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

key=""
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
