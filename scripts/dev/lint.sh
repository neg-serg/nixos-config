#!/usr/bin/env bash
# The `just lint` suite: every repo gate, run concurrently.
#
# Each gate is one function below; GATES is the ordered table. The gates only
# read the tree, so they run at the same time (bounded by LINT_JOBS, default
# nproc) and their output is captured, then replayed in table order. The report
# reads top-to-bottom like the serial suite it replaces; only the wall time
# changed. A gate that fails does not cancel the others: everything runs, every
# failure is reported, and the exit status is 1 when any gate failed.
#
# Knobs, all environment variables:
#   LINT_JOBS  gates in flight (default nproc)
#   PMAP_JOBS  per-gate fan-out for the checkers that parallelise files
#              (default LINT_JOBS/2, 2..16): the gates already run side by
#              side, so one gate does not get the whole box. Sixteen is the
#              knee on this box — 32 oversubscribes and slows the per-file checkers.
#   LINT_TIMING=1  append each gate's wall time to the report, in table order.
#   LINT_COLOR=always|never  force the colour decision (below); the default is
#              on for a terminal and off for a pipe, and NO_COLOR turns it off.
#              verdict (the cache section below explains what the key covers).
#
# Missing tools are a skip with a notice, not a failure — same policy as the
# individual gates; this driver does not decide which tools exist.
#
# Usage: lint.sh [repo-root]
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
CHANGED=0
if [ "${1:-}" = "--changed" ]; then
  CHANGED=1
  shift
fi
REPO_ROOT="$(repo_root "${1:-}")"
cd "$REPO_ROOT"

# ── colour ───────────────────────────────────────────────────────────────────
# A gate's output is captured to a file and replayed afterwards, so a tool
# inside it sees a pipe rather than the terminal and drops its colour even when
# the report ends up on one. The decision is therefore made once, here, against
# the suite's own stdout, and the gates receive it as explicit per-tool flags.
# A global FORCE_COLOR is the blunt version of that: it would also recolour
# `nix`, `git` and `just`, whose output some gates parse.
#
# Not every tool can be steered: statix writes SGR codes even into a pipe (it
# honours neither NO_COLOR nor CLICOLOR) and deadnix writes none at all, so
# those two keep whatever they do on their own.
case "${LINT_COLOR:-auto}" in
  always | 1 | yes) colour=1 ;;
  never | 0 | no) colour=0 ;;
  *)
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
      colour=1
    else
      colour=0
    fi
    ;;
esac

if [ "$colour" -eq 1 ]; then
  c_reset=$'\033[0m' c_dim=$'\033[2m' c_bold=$'\033[1m'
  c_pass=$'\033[1;32m' c_fail=$'\033[1;31m' c_warn=$'\033[1;33m'
  ruff_colour=(--color always)
  taplo_colour=(--colors always)
  selene_colour=(--color Always)
else
  c_reset='' c_dim='' c_bold=''
  c_pass='' c_fail='' c_warn=''
  ruff_colour=(--color never)
  taplo_colour=(--colors never)
  selene_colour=(--color Never)
fi

LINT_JOBS="${LINT_JOBS:-$(nproc 2> /dev/null || echo 4)}"
if ! [ "$LINT_JOBS" -ge 1 ] 2> /dev/null; then
  LINT_JOBS=$(nproc 2> /dev/null || echo 4)
fi
if [ -z "${PMAP_JOBS:-}" ]; then
  PMAP_JOBS=$((LINT_JOBS / 2))
  [ "$PMAP_JOBS" -ge 2 ] || PMAP_JOBS=2
  [ "$PMAP_JOBS" -le 16 ] || PMAP_JOBS=16
fi
export PMAP_JOBS

# ── the gates ────────────────────────────────────────────────────────────────

gate_nix() {
  statix check -c tooling/statix.toml -- .
  deadnix --fail .
  # Repo-wide Nix anti-patterns (with-pkgs forms, ExecStart file/dir mutations,
  # bare `with lib`). Rule list and env gates:
  #   bash scripts/dev/lint-guards.sh --list
  bash "$REPO_ROOT/scripts/dev/lint-guards.sh" "$REPO_ROOT"
}

gate_python() {
  # ruff first, then black: under `set -e` a failing ruff aborts the gate, so
  # black's success cannot mask it.
  if git ls-files -- '*.py' > /dev/null 2>&1; then
    ruff check "${ruff_colour[@]}" --config tooling/pyproject.toml -- .
    # Feed Black an explicit file list instead of letting it walk the tree
    # (one process, no per-directory discovery): keeps the same checks but
    # avoids ~90 ms of tree walking on this host. Exclude kitty and the local
    # nix dump exactly like the previous --extend-exclude did.
    git ls-files --cached --others --exclude-standard -z -- '*.py' \
      | while IFS= read -r -d '' file; do
        case "$file" in
          files/kitty/* | nix/*) continue ;;
        esac
        [ -f "$file" ] && printf '%s\0' "$file"
      done \
      | xargs -0 -r black --check --line-length 79 --config tooling/pyproject.toml
  fi
}

gate_toml() {
  # Tracked files only: a bare `taplo lint` follows result/ into the nix store
  # (pyright's typeshed alone is ~200 METADATA.toml) plus the local nix/ dump,
  # for ~1s of pointless walking. RUST_LOG=warn hides taplo's file-list INFO.
  if command -v taplo > /dev/null 2>&1; then
    git ls-files -z -- '*.toml' 2> /dev/null \
      | RUST_LOG=warn xargs -0 -r taplo lint "${taplo_colour[@]}"
  else
    printf '%s\n' "${c_warn}taplo not found — skipping TOML lint${c_reset}"
  fi
}

gate_lua() {
  # Lua (non-nvim; nvim is a vendored config)
  if command -v selene > /dev/null 2>&1; then
    selene "${selene_colour[@]}" --config tooling/selene.toml files/gui files/mpv
  else
    printf '%s\n' "${c_warn}selene not found — skipping Lua lint${c_reset}"
  fi
}

gate_music() {
  # Music index/similar payloads: offline stub-embedder selftests (no
  # torch/model/venv), skipped with a notice when python3 is missing — same
  # style as the rustfmt/selene gates.
  if command -v python3 > /dev/null 2>&1; then
    just music-selftest
  else
    printf '%s\n' "${c_warn}python3 not found — skipping music payload selftest${c_reset}"
  fi
}

gate_hyprland_vars() {
  bash "$REPO_ROOT/scripts/dev/check-hyprland-vars.sh" "$REPO_ROOT"
}

gate_relative_paths() {
  bash "$REPO_ROOT/scripts/dev/check-relative-paths.sh" "$REPO_ROOT"
}

gate_absolute_home() {
  bash "$REPO_ROOT/scripts/dev/check-absolute-home.sh" "$REPO_ROOT"
}

gate_doc_links() {
  bash "$REPO_ROOT/scripts/dev/check-doc-links.sh" "$REPO_ROOT"
}

# One domain = one directory with a default.nix; modules/README.md holds the
# only hand-kept copy of that list, so the gate compares both directions.
gate_domain_map() {
  bash "$REPO_ROOT/scripts/dev/check-domain-map.sh" "$REPO_ROOT"
}

gate_markdown_language() {
  bash "$REPO_ROOT/scripts/dev/check-markdown-language.sh"
}

# Vale prose lint, error level only: a real spellchecker (Vale.Spelling) plus the
# Google rules that are not house-style opinions. The rule list stays in
# files/vale/.vale.ini — the one config the editor uses too — but its StylesPath
# is the deployed store copy, which lags the checkout and may not have the
# vocabulary yet, so the gate rewrites that line to point at the tree and runs
# with --no-global.
gate_prose() {
  if ! command -v vale > /dev/null 2>&1; then
    printf '%s\n' "${c_warn}vale not found — skipping prose lint${c_reset}"
    return 0
  fi
  local cfg rc=0
  cfg=$(mktemp "${TMPDIR:-/tmp}/vale.XXXXXXXX.ini")
  sed "s#^StylesPath = .*#StylesPath = $REPO_ROOT/files/vale/styles#" \
    "$REPO_ROOT/files/vale/.vale.ini" > "$cfg"
  # `git ls-files` can list a markdown that is gone from the worktree — a
  # deleted file still in the index, or a pathspec commit whose temporary index
  # keeps the rest of HEAD. Vale fails on a missing argument, so feed it only
  # paths that still exist (same guard as the osh gate).
  git ls-files -z -- '*.md' \
    | while IFS= read -r -d '' file; do
      [ -e "$file" ] || continue
      printf '%s\0' "$file"
    done \
    | xargs -0 -n 20 -P 4 -r vale --no-global --config "$cfg" --minAlertLevel=error \
      --output=line \
    || rc=$?
  rm -f -- "$cfg"
  return "$rc"
}

gate_repo_stats() {
  bash "$REPO_ROOT/scripts/dev/repo-stats.sh" --check "$REPO_ROOT"
}

gate_all_syntax() {
  bash "$REPO_ROOT/scripts/dev/check-all-syntax.sh" "$REPO_ROOT"
}

gate_osh_syntax() {
  bash "$REPO_ROOT/scripts/dev/check-osh-syntax.sh" "$REPO_ROOT"
}

gate_annotations() {
  bash "$REPO_ROOT/scripts/dev/check-package-annotations.sh" "$REPO_ROOT"
}

# The zsh syntax theme and LS_COLORS are two tables for the same shell; this
# gate keeps them on one palette and on the same colour per extension.
gate_shell_palette() {
  bash "$REPO_ROOT/scripts/dev/check-shell-palette.sh" "$REPO_ROOT"
}

# Ordered gate table. Order is the report order; execution is concurrent.
GATES=(
  nix
  python
  toml
  lua
  music
  hyprland_vars
  relative_paths
  absolute_home
  doc_links
  domain_map
  markdown_language
  prose
  repo_stats
  all_syntax
  shell_palette
  osh_syntax
  annotations
)

# With `--changed`, a gate listed here runs only when a file it covers changed
# vs HEAD (staged + unstaged). Gates not listed always run: they are cheap or
# tree-wide by nature. Patterns are space-separated git pathspecs.
declare -A GATE_PATHS=(
  [nix]='*.nix'
  [python]='*.py'
  [toml]='*.toml'
  [lua]='*.lua *.luau'
  [music]='*music*'
  [hyprland_vars]='*hypr*'
  [doc_links]='*.md'
  [markdown_language]='*.md'
  [prose]='*.md'
  [all_syntax]='*.lua *.luau *.js *.json *.jsonc *.toml *.css'
  [osh_syntax]='*.sh *.bash'
  [annotations]='modules/*'
)

gate_changed() {
  # Unquoted on purpose: the pattern string is a list of pathspecs.
  git diff HEAD --name-only -- ${GATE_PATHS[$1]} | head -1 | grep -q .
}

# ── runner ───────────────────────────────────────────────────────────────────

TMP="$(mktemp -d "${TMPDIR:-/tmp}/lint.XXXXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Launch every gate, keeping at most LINT_JOBS in flight. The exit status is
# written by the subshell, not read with `wait`: the throttle below reaps jobs
# with `wait -n`, and a reaped pid cannot be waited on again.
declare -a pids=()
running=0
for name in "${GATES[@]}"; do
  if [ "$CHANGED" -eq 1 ] && [ -n "${GATE_PATHS[$name]:-}" ] && ! gate_changed "$name"; then
    (
      printf '0\n' > "$TMP/$name.rc"
      printf '%s %s\n' "$EPOCHREALTIME" "$EPOCHREALTIME" > "$TMP/$name.time"
      printf '>>> %s (skipped: no relevant changes)\n' "$name" > "$TMP/$name.log"
    ) &
    pids+=("$!")
    continue
  fi
  (
    start=$EPOCHREALTIME
    rc=0
    "gate_$name" || rc=$?
    printf '%s\n' "$rc" > "$TMP/$name.rc"
    printf '%s %s\n' "$start" "$EPOCHREALTIME" > "$TMP/$name.time"
  ) > "$TMP/$name.log" 2>&1 &
  pids+=("$!")
  running=$((running + 1))
  if [ "$running" -ge "$LINT_JOBS" ]; then
    wait -n || true
    running=$((running - 1))
  fi
done

failed=()
for ((i = 0; i < ${#GATES[@]}; i++)); do
  name="${GATES[$i]}"
  wait "${pids[$i]}" 2> /dev/null || true
  rc=$(cat "$TMP/$name.rc" 2> /dev/null || echo 1)
  if [ "$rc" -eq 0 ]; then
    printf '\n%s>>>%s %s%s%s\n' "$c_dim" "$c_reset" "$c_pass" "$name" "$c_reset"
  else
    printf '\n%s>>>%s %s%s (FAILED)%s\n' \
      "$c_dim" "$c_reset" "$c_fail" "$name" "$c_reset"
    failed+=("$name")
  fi
  if [ -s "$TMP/$name.log" ]; then
    cat "$TMP/$name.log"
    if [ -n "$(tail -c 1 "$TMP/$name.log")" ]; then
      printf '\n'
    fi
  fi
done

# Gate wall times, on request: the table order is the report order, so a slow
# gate is found without re-running the suite with tracing.
if [ "${LINT_TIMING:-0}" = 1 ]; then
  printf '%s\n' "${c_bold}lint: gate wall times${c_reset}"
  {
    for name in "${GATES[@]}"; do
      read -r start end < "$TMP/$name.time" 2> /dev/null || continue
      printf '%s %s %s\n' "$name" "$start" "$end"
    done
  } | awk '{ printf "  %-18s %6.2fs\n", $1, $3 - $2 }'
  echo
fi

echo
if [ "${#failed[@]}" -eq 0 ]; then
  printf '%slint: all %s gates passed%s\n' "$c_pass" "${#GATES[@]}" "$c_reset"
  exit 0
fi
printf '%slint: %s of %s gates failed: %s%s\n' \
  "$c_fail" "${#failed[@]}" "${#GATES[@]}" "${failed[*]}" "$c_reset" >&2
exit 1
