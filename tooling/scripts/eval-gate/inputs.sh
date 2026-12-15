#!/usr/bin/env bash
# Tier A: the evaluation input set. `collect_inputs` discovers every existing
# repo path named by a Nix path literal or a double-quoted string anywhere in a
# `.nix` file, `key_material_a` hashes exactly that set, and `in_paths` /
# `in_dirs` / `NORM` are this file's state. Scanning the whole corpus rather
# than only `readFile`-like call lines catches multiline calls, path literals
# and helper indirection; over-approximation costs a cache miss, a missed input
# serves a stale answer. The boundary is the tier-A key: tier B keys the whole
# tree (tree.sh), so nothing here may leak into it, and the discovery rules
# must stay next to the hash that depends on them.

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
  local IFS=/ part n joined="$1/$2"
  NORM=""
  # Split a variable, not `$1/$2`: literal characters in the word (the `/`
  # between the expansions) are not IFS delimiters, so the old form kept the
  # leading ./ or ../ prefix and never normalized anything.
  for part in $joined; do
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
  local file kind tok base

  declare -gA input_seen=()

  # Every double-quoted literal and Nix path literal in the `.nix` corpus, as
  # `file<TAB>kind<TAB>literal`: one `git grep --untracked` and one awk pass.
  # The search includes comments and embedded shell strings, deliberately: a
  # false candidate that happens to name an existing file only costs a miss.
  while IFS=$'\t' read -r file kind tok; do
    case "$tok" in
      '' | *'$'* | *' '*) continue ;; # computed or prose, not a literal path
    esac
    case "$tok" in
      /* | :*) continue ;; # absolute, store or URL-like: not a repo-relative input
    esac
    case "$tok" in
      . | ..) continue ;;
    esac
    case "$tok" in
      */* | *.*) : ;;
      *) continue ;;
    esac

    base="${file%/*}"
    if [ "$base" = "$file" ]; then base=""; fi

    if [ "$kind" = q ]; then
      # Quoted paths are usually repo-root relative (`neg.path "files/x"`),
      # but some call sites name a file next to the module; try both.
      normpath "." "$tok"
      add_input "$NORM"
      if [ -n "$base" ]; then
        normpath "$base" "$tok"
        add_input "$NORM"
      fi
    else
      # A Nix path literal resolves against the directory of its file.
      normpath "${base:-.}" "$tok"
      add_input "$NORM"
    fi
  done < <(
    git -C "$REPO_ROOT" grep -n --untracked -E '["]|\.\.?/' -- '*.nix' \
      | awk '
          {
            line = $0
            file = ""
            if (match(line, /^[^:]*:[0-9]+:/)) {
              file = substr(line, 1, index(line, ":") - 1)
              line = substr(line, RLENGTH + 1)
            }
            rest = line
            while (match(rest, /"[^"]*"/)) {
              lit = substr(rest, RSTART + 1, RLENGTH - 2)
              if (length(lit) >= 2 && length(lit) <= 200 && lit !~ /[[:space:]]/ && lit !~ /:/ && lit !~ /\$/) {
                printf "%s\tq\t%s\n", file, lit
              }
              rest = substr(rest, RSTART + RLENGTH)
            }
            rest = line
            while (match(rest, /\.\.?\/[A-Za-z0-9_.+@\/-]+/)) {
              lit = substr(rest, RSTART, RLENGTH)
              if (length(lit) <= 200 && lit !~ /\$/) {
                printf "%s\tp\t%s\n", file, lit
              }
              rest = substr(rest, RSTART + RLENGTH)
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
  local -a spec=(':(glob)*.nix' ':(glob)**/*.nix' '.tack/pins.toml' '.tack/pins.lock.json' '.tack/default.nix')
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
