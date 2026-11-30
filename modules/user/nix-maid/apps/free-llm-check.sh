# free-llm-check — prove that every armed free route can drive an agent turn.
#
# The route table is not copied here: it is read from the deployed terminal
# profile (`cordis.patch.yml`), so this checks the routes the model picker
# actually shows and the two cannot drift apart.
#
# The pass criterion is the harness itself: one real run that has to read a
# random token with a tool and answer with it. A raw HTTP probe is not enough
# and used to report PASS here while the route was broken — the
# OpenAI-compatible Gemini endpoint answers a plain chat and then refuses the
# first tool-call turn with "INVALID_REQUEST: 400 status code (no body)".
#
# Usage: free-llm-check [ROUTE...]    default: every route in the profile
# Env:   FREE_LLM_PROXY               HTTP proxy for the probe (sing-box inbound)
#        FREE_LLM_TIMEOUT             per route, seconds (default 300)
#        FREE_LLM_PROFILE_PATCH       profile patch to read
#        DSH_BIN                      harness binary to probe with
#
# The probe spends real quota: one route needs the turn, its tool follow-up and
# the session-title request.
#
# Exit status: 0 when every armed route passed or was skipped, 1 when any armed
# route failed.

set -uo pipefail

export PATH=/run/current-system/sw/bin:$PATH

PROXY="${FREE_LLM_PROXY:-http://127.0.0.1:10812}"
TIMEOUT="${FREE_LLM_TIMEOUT:-300}"
KEY_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/dsh/free-llm.env"
PATCH="${FREE_LLM_PROFILE_PATCH:-$HOME/.dsh/profiles/tui/cordis.patch.yml}"
DSH_BIN="${DSH_BIN:-@dshBin@}"

if [ ! -e "$KEY_FILE" ]; then
  mkdir -p "$(dirname "$KEY_FILE")"
  (
    umask 077
    cat > "$KEY_FILE" << 'TEMPLATE'
# Free LLM routes for dsh. Paste the key after `=`, keep the file mode 0600.
# Gemini free tier (no card):  https://aistudio.google.com/apikey
# Kimi Code (membership):      https://www.kimi.com/code/console
# Z.ai GLM Flash (free):       https://docs.z.ai/guides/overview/pricing
# SambaNova free tier:         https://docs.sambanova.ai/docs/en/models/rate-limits
# Alibaba free quota:          https://www.alibabacloud.com/help/en/model-studio/new-free-quota
GEMINI_API_KEY=
KIMI_API_KEY=
ZAI_API_KEY=
SAMBANOVA_API_KEY=
DASHSCOPE_API_KEY=
# Local routes take no real key; the adapters only need the variables set.
OLLAMA_API_KEY=local
LLAMA_SWAP_API_KEY=local
TEMPLATE
  )
  echo "free-llm-check: created $KEY_FILE — paste your free keys there."
fi

# shellcheck disable=SC1090
[ -r "$KEY_FILE" ] && {
  set -a
  . "$KEY_FILE"
  set +a
}

# The local routes take no real key — mirror the wrapper's and the credentials
# service's dummy values so the check does not skip them in a shell that never
# went through `dsh`.
export OLLAMA_API_KEY="${OLLAMA_API_KEY:-local}"
export LLAMA_SWAP_API_KEY="${LLAMA_SWAP_API_KEY:-local}"

# The harness resolves an `apiKeyEnv` through its credentials service as well as
# the environment (`~/.dsh/.credentials.yaml` holds the local dummy keys), and
# the per-route probe runs in a throwaway DSH_HOME that cannot see that store.
# Read the single needed value out of it rather than copying the store: a route
# whose key lives only there would otherwise be reported as unarmed.
CREDENTIALS="${DSH_HOME:-$HOME/.dsh}/.credentials.yaml"
credential_value() {
  [ -r "$CREDENTIALS" ] || return 1
  yq -r --arg k "$1" '.refs[$k] // ""' "$CREDENTIALS" 2> /dev/null
}

for tool in yq jq timeout; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "free-llm-check: $tool is not on PATH" >&2
    exit 1
  fi
done

if [ ! -f "$PATCH" ]; then
  echo "free-llm-check: $PATCH not found — is the tui profile installed?" >&2
  exit 1
fi

pass=0
fail=0
skip=0
throttled=0

providers="$(mktemp)"
work="$(mktemp -d "${TMPDIR:-/tmp}/free-llm-check.XXXXXX")"
trap 'rm -rf "$providers" "$work"' EXIT

if ! yq -o=json '.[] | select(.id == "llm-pi-ai") | .config.providers' "$PATCH" > "$providers" 2> "$work/yq.err"; then
  echo "free-llm-check: cannot read the providers from $PATCH:" >&2
  sed -n '1,3p' "$work/yq.err" >&2
  exit 1
fi
if [ "$(jq -r 'if type == "object" then "ok" else "missing" end' "$providers" 2> /dev/null)" != ok ]; then
  echo "free-llm-check: $PATCH declares no llm-pi-ai providers" >&2
  exit 1
fi

echo "free-llm-check: routes from $PATCH; harness $DSH_BIN; proxy $PROXY"

if [ "$#" -gt 0 ]; then
  routes=("$@")
else
  mapfile -t routes < <(jq -r 'keys[]' "$providers")
fi

# probe_route NAME MODEL PROVIDER_JSON
probe_route() {
  local name="$1" model="$2" provider="$3"
  local home token out rc

  home="$work/$name"
  mkdir -p "$home/profiles/probe"
  # The token is the pass criterion: it is not in the prompt, so only a run
  # that actually called a tool can answer with it.
  token="$(head -c 16 /dev/urandom | base32 | tr '[:upper:]' '[:lower:]' | tr -d '=')"
  printf '%s\n' "$token" > "$home/token.txt"

  cat > "$home/profiles/probe/package.json" << 'JSON'
{
  "name": "dsh-profile-probe",
  "version": "0.0.0",
  "private": true,
  "dependencies": {},
  "dsh": {
    "profile": {
      "bundles": [
        "@deepseek-ai/dsh-base",
        "@deepseek-ai/dsh-headless"
      ],
      "patchReload": "startup"
    }
  }
}
JSON
  {
    printf -- '- id: llm-pi-ai\n  config:\n    providers:\n      %s:\n' "$name"
    printf '%s' "$provider" | yq -p=json -o=yaml '.' | sed 's/^/        /'
    printf -- '- id: agent-default-model\n  config:\n    provider: %s\n    model: %s\n' "$name" "$model"
  } > "$home/profiles/probe/cordis.patch.yml"

  out="$(cd "$home" && DSH_HOME="$home" \
    NODE_USE_ENV_PROXY=1 HTTPS_PROXY="$PROXY" \
    NO_PROXY="127.0.0.1,localhost,::1,api.deepseek.com" \
    timeout "$TIMEOUT" "$DSH_BIN" --profile probe \
    "Read ./token.txt with a tool (bash: cat ./token.txt) and reply with exactly its contents, nothing else." 2>&1)"
  rc=$?

  if [ "$rc" -eq 0 ] && [ "${out#*"$token"}" != "$out" ]; then
    printf '%-12s %-34s PASS  tool call answered\n' "$name" "$model"
    pass=$((pass + 1))
  elif [ "${out#*QUOTA}" != "$out" ] || [ "${out#*429}" != "$out" ]; then
    printf '%-12s %-34s THROTTLED  %s\n' "$name" "$model" \
      "$(printf '%s' "$out" | head -c 150 | tr '\n' ' ')"
    throttled=$((throttled + 1))
  else
    printf '%-12s %-34s FAIL  %s\n' "$name" "$model" \
      "$(printf '%s' "$out" | head -c 300 | tr '\n' ' ')"
    fail=$((fail + 1))
  fi
}

for route in "${routes[@]}"; do
  keyenv="$(jq -r --arg r "$route" '.[$r].apiKeyEnv // ""' "$providers")"
  model="$(jq -r --arg r "$route" '.[$r].models[0].id // ""' "$providers")"
  provider="$(jq -c --arg r "$route" '.[$r] // empty' "$providers")"

  if [ -z "$provider" ]; then
    printf '%-12s %-34s SKIP  no such route in the profile\n' "$route" "-"
    skip=$((skip + 1))
    continue
  fi
  if [ -z "$model" ]; then
    printf '%-12s %-34s SKIP  the route lists no models\n' "$route" "-"
    skip=$((skip + 1))
    continue
  fi
  if [ -n "$keyenv" ]; then
    if [ -z "${!keyenv:-}" ]; then
      stored="$(credential_value "$keyenv" || true)"
      [ -n "$stored" ] && export "$keyenv=$stored"
    fi
    if [ -z "${!keyenv:-}" ]; then
      printf '%-12s %-34s SKIP  %s is unset\n' "$route" "$model" "$keyenv"
      skip=$((skip + 1))
      continue
    fi
  fi

  probe_route "$route" "$model" "$provider"
done

printf '\n%d passed, %d throttled, %d failed, %d skipped\n' \
  "$pass" "$throttled" "$fail" "$skip"

if [ "$fail" -gt 0 ]; then
  exit 1
fi
