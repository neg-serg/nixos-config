set -euo pipefail

base="http://127.0.0.1:11235"
unit="crawl4ai-server"

usage() {
  cat << 'EOF'
usage: crawl4ai <command> [args]

  up          start the local server (user unit, podman)
  down        stop it
  pull        pull the pinned image (first run only, ~2–3 GB)
  status      unit state + GET /health
  logs        follow the unit journal
  token       print the API token (gopass api/crawl4ai)
  md URL      POST /md and print the Markdown
EOF
}

case "${1:-}" in
  up)
    systemctl --user start "$unit"
    for _ in {1..40}; do
      if curl -fsS "$base/health" > /dev/null 2>&1; then
        echo "crawl4ai ready on $base (playground: $base/playground)"
        exit 0
      fi
      sleep 1
    done
    echo "unit started, but $base/health is silent — a first-run image" >&2
    echo "pull can take minutes: journalctl --user -u $unit -f" >&2
    exit 1
    ;;
  down)
    systemctl --user stop "$unit"
    ;;
  pull)
    podman pull @image@
    ;;
  status)
    systemctl --user --no-pager --lines=0 status "$unit" || true
    echo "---"
    echo "split proxy: $(systemctl --user is-active crawl4ai-split-proxy 2> /dev/null || true)"
    curl -fsS "$base/health" || {
      echo "no answer from $base/health" >&2
      exit 1
    }
    echo
    ;;
  logs)
    journalctl --user -u "$unit" -f
    ;;
  token)
    gopass show -o @tokenEntry@
    ;;
  md)
    [ -n "${2:-}" ] || {
      echo "usage: crawl4ai md URL" >&2
      exit 2
    }
    curl -fsS -X POST "$base/md" \
      -H "Authorization: Bearer $(gopass show -o @tokenEntry@)" \
      -H "Content-Type: application/json" \
      -d "$(jq -cn --arg url "$2" '{url: $url}')" \
      | jq -r .markdown
    ;;
  *)
    usage
    exit 2
    ;;
esac
