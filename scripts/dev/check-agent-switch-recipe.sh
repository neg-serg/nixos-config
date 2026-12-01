#!/usr/bin/env bash
# Exercise the real agent-switch recipe against stubbed systemctl/journalctl.
# The recipe's request and current-system paths are redirected to a scratch root;
# no service is started and the live switch request is never touched.
set -euo pipefail

justfile=${1:?usage: check-agent-switch-recipe.sh <Justfile>}

work=$(mktemp -d "${TMPDIR:-/tmp}/trantor-agent-switch-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

stubs="$work/stubs"
mkdir -p "$stubs"
bash_bin=$(command -v bash)

printf '#!%s\n' "$bash_bin" > "$stubs/systemctl"
cat >> "$stubs/systemctl" << 'EOF'
set -u
cmd=${1:-}
shift || true
case "$cmd" in
  cat)
    exit 0
    ;;
  start)
    touch "$START_MARKER"
    if [[ "${SCENARIO:-}" == "success" ]]; then
      rm -f "$REQUEST"
      ln -sfn "$REQUESTED" "$CURRENT"
    fi
    if [[ "${SCENARIO:-}" == "launcher-fail" ]]; then
      exit 42
    fi
    exit 0
    ;;
  is-active)
    case "${SCENARIO:-}" in
      success|worker-fail|launcher-fail)
        exit 1
        ;;
      active-then-fail)
        n=$(cat "$COUNT_FILE" 2>/dev/null || printf '0')
        n=$((n + 1))
        printf '%s\n' "$n" > "$COUNT_FILE"
        if (( n <= 2 )); then
          exit 0
        fi
        exit 1
        ;;
    esac
    exit 1
    ;;
  show)
    printf 'ActiveState=inactive\nExecMainStatus=0\n'
    exit 0
    ;;
esac
exit 0
EOF

printf '#!%s\n' "$bash_bin" > "$stubs/journalctl"
cat >> "$stubs/journalctl" << 'EOF'
exit 0
EOF

printf '#!%s\n' "$bash_bin" > "$stubs/sleep"
cat >> "$stubs/sleep" << 'EOF'
exit 0
EOF

chmod +x "$stubs"/*

requested=/nix/store/00000000000000000000000000000000-nixos-system-test
old=/nix/store/11111111111111111111111111111111-nixos-system-old

run_case() {
  local name=$1 expected_rc=$2 expected_current=$3 expect_request=$4 expect_start=$5
  local case_root="$work/$name"
  mkdir -p "$case_root"
  ln -sfn "$old" "$case_root/current-system"

  if [[ "$name" == "write-fail" ]]; then
    : > "$case_root/.agent"
  fi

  local body
  body=$(just --justfile "$justfile" --show agent-switch \
    | awk 'seen { print } /^agent-switch / { seen=1 }' \
    | sed -e "s#{{ toplevel }}#$requested#g" \
      -e "s#{{toplevel}}#$requested#g" \
      -e "s#/etc/nixos#$case_root#g" \
      -e "s#/run/current-system#$case_root/current-system#g" \
      -e 's/^    //')
  printf '%s\n' "$body" > "$case_root/recipe.sh"

  local rc=0
  (
    export PATH="$stubs:$PATH"
    export SCENARIO="$name"
    export REQUEST="$case_root/.agent/switch-request"
    export REQUESTED="$requested"
    export CURRENT="$case_root/current-system"
    export START_MARKER="$case_root/start-called"
    export COUNT_FILE="$case_root/count"
    bash "$case_root/recipe.sh" > "$case_root/output" 2>&1
  ) || rc=$?

  [[ "$rc" -eq "$expected_rc" ]] || {
    echo "FAIL $name: rc=$rc expected $expected_rc" >&2
    cat "$case_root/output" >&2
    return 1
  }

  local current
  current=$(readlink -f "$case_root/current-system")
  [[ "$current" == "$expected_current" ]] || {
    echo "FAIL $name: current=$current expected $expected_current" >&2
    return 1
  }

  if [[ "$expect_start" == yes ]]; then
    [[ -f "$case_root/start-called" ]] || {
      echo "FAIL $name: launcher was not started" >&2
      return 1
    }
  else
    [[ ! -f "$case_root/start-called" ]] || {
      echo "FAIL $name: launcher started after request write failure" >&2
      return 1
    }
  fi

  if [[ "$expect_request" == present ]]; then
    [[ -f "$case_root/.agent/switch-request" ]] || {
      echo "FAIL $name: request missing" >&2
      return 1
    }
  else
    [[ ! -f "$case_root/.agent/switch-request" ]] || {
      echo "FAIL $name: request unexpectedly present" >&2
      return 1
    }
  fi

  echo "PASS $name (rc=$rc)"
}

run_case success 0 "$requested" absent yes
run_case worker-fail 1 "$old" present yes
run_case active-then-fail 1 "$old" present yes
run_case launcher-fail 42 "$old" present yes
run_case write-fail 1 "$old" absent no

echo "agent-switch recipe: OK"
