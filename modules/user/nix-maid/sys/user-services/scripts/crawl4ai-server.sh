set -euo pipefail

CRAWL4AI_API_TOKEN="$(gopass show -o @tokenEntry@)"
export CRAWL4AI_API_TOKEN

# Egress routing for the browser: name the split router, not the SOCKS
# proxy. The router decides per SNI; the value is exported so `-e NAME`
# copies it into the container without putting it into podman's argv.
CRAWL4AI_UPSTREAM_PROXY="http://host.containers.internal:@splitProxyPort@"
export CRAWL4AI_UPSTREAM_PROXY

# /execute_js answers 403 unless this flag is set; it also unlocks the
# js_code step in /crawl (run page JS before extraction).
CRAWL4AI_EXECUTE_JS_ENABLED=true
export CRAWL4AI_EXECUTE_JS_ENABLED

# --shm-size=1g: Chromium needs more than the 64M default for tabs.
# --rm: a crash leaves no stopped container behind; systemd restarts the
# unit and podman creates a fresh one.
#
# --http-proxy=false: podman copies the host's http(s)_proxy into the
# container, where 127.0.0.1 is the container's own loopback and every
# fetch dies with ERR_TUNNEL_CONNECTION_FAILED. The explicit upstream
# (CRAWL4AI_UPSTREAM_PROXY, above) points at the split router instead;
# the routing decision for rutracker lives there.
exec podman run --rm --name crawl4ai \
  --shm-size=1g \
  --http-proxy=false \
  -p 127.0.0.1:11235:11235 \
  -e CRAWL4AI_API_TOKEN \
  -e CRAWL4AI_UPSTREAM_PROXY \
  -e CRAWL4AI_EXECUTE_JS_ENABLED \
  @image@
