#!/usr/bin/env bash
# Tier B: the whole-tree key. `key_material_b` pins the identity of every
# tracked path plus the working-tree identity of everything `git status` calls
# dirty or untracked, so a rollout can never be served a drvPath from a tree it
# did not evaluate. It lives apart from inputs.sh because the two keys answer
# different questions and must not grow into each other: a change that narrows
# this key needs an evaluation dependency proof, not a smaller function.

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
