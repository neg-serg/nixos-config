#!/usr/bin/env bash
# The cache: where entries live (`resolve_cache_dir`), the scratch files and
# the key hash (`key_scratch`, `compute_key`), and the two helpers that make a
# stored answer auditable (`write_record`, `show_record`). Keeping them
# together keeps one invariant visible: everything written beside an entry is
# derived from the same key material. The scratch-file names and `key` are this
# file's state; `cache_dir` is resolved by the entry because --no-cache is an
# entry decision.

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

# Tier-B answers name store paths produced by evaluation. A `.drv` can be
# garbage-collected while the tree key still matches; returning it would hand
# build-toplevel.sh a path that no longer exists. `nix path-info` checks both
# registration and presence. The toplevel output is not required: evaluation
# does not realise it, so requiring it would turn every pre-build run into a
# miss. Non-canonical answers are checked only when the cached value itself is
# a `.drv` path, so arbitrary custom attrs keep their old semantics.
store_path_live() {
  local path="$1"
  case "$path" in
    /nix/store/*) : ;;
    *) return 1 ;;
  esac
  "$NIX" path-info "$path" > /dev/null 2>&1
}

cache_entry_live() {
  local value="$1" drv
  if [ "$tier" != b ]; then
    return 0
  fi
  if [ "$canonical" -eq 1 ]; then
    drv="$(printf '%s\n' "$value" | jq -r '.drvPath // empty' 2> /dev/null)" || return 1
  else
    case "$value" in
      /nix/store/*.drv) drv="$value" ;;
      *) return 0 ;;
    esac
  fi
  [ -n "$drv" ] && store_path_live "$drv"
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
