#!/usr/bin/env bash
# The evaluation itself: the primop probe and the expression shapes
# (`detect_parallel`, `tier_b_expr`), the attribute split they need, the
# canonical answer-set check and its rendering, and the single live `nix eval`
# (`live_eval`). This is the seam between the cache and Nix: nothing here reads
# or writes a cache entry, so a cache bug and an evaluation bug stay separable.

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
