#!/usr/bin/env bash
# Probe the Caddy HTTPS entry point and the services behind it.
#
# Why: the web services are being moved from "listen on net1" to "listen on
# loopback, reachable through Caddy" one at a time. Each step needs the same
# evidence — the TLS port answers, it rejects a request without credentials,
# and it proxies to the service — and that evidence has to come from the host
# itself, not from a config diff.
#
# Usage: check-lan-https.sh [--host ADDRESS] [--secret FILE]
#   --host    address Caddy listens on (default 192.168.0.10)
#   --secret  encrypted password file (default secrets/caddy-basic-auth.sops.yaml)
#
# Exit status: 0 when every configured site behaves, 1 otherwise.
# The password is read with `sops -d` and only ever passed to curl's -u; it is
# never echoed.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
host=192.168.0.10
secret="$repo_root/secrets/caddy-basic-auth.sops.yaml"

while [ $# -gt 0 ]; do
  case "$1" in
    --host)
      host=$2
      shift 2
      ;;
    --secret)
      secret=$2
      shift 2
      ;;
    -h | --help)
      cat << 'EOF'
check-lan-https.sh [--host ADDRESS] [--secret FILE]

Probes https://ADDRESS:{8443,8444,8445}/ (policy.nix features.net.caddy.vhosts):
rejects anonymous access, accepts the Basic-auth credential from the encrypted
secret, and forwards to the upstream.

  --host    address Caddy listens on (default 192.168.0.10)
  --secret  encrypted password file (default secrets/caddy-basic-auth.sops.yaml)

Rollback after a failed probe: sudo nixos-rebuild switch --rollback
EOF
      exit 0
      ;;
    *)
      printf 'unknown argument: %s\n' "$1" >&2
      exit 2
      ;;
  esac
done

# user <bcrypt-hash> is the Caddy credential; only the user name is needed here,
# the password comes from the encrypted file.
user=$(awk '{ print $1 }' "$repo_root/files/net/caddy-basic-auth")
password=$(sops -d "$secret" | sed -n 's/^password:[[:space:]]*//p' | tr -d '"' | tr -d '\r')
[ -n "$password" ] || {
  printf 'FAIL: %s has no password field\n' "$secret" >&2
  exit 1
}

fail=0
check() {
  local port=$1 name=$2
  local code anon
  anon=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 8 "https://$host:$port/" || true)
  code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 -u "$user:$password" "https://$host:$port/" || true)
  if [ "$anon" = 401 ] || [ "$anon" = 403 ]; then
    printf 'ok   %-6s :%s rejects anonymous (%s)' "$name" "$port" "$anon"
  elif [ "$anon" = 000 ]; then
    printf 'FAIL %-6s :%s does not answer' "$name" "$port" >&2
    fail=1
    return
  else
    printf 'FAIL %-6s :%s answered %s without credentials' "$name" "$port" "$anon" >&2
    fail=1
    return
  fi
  if [ "$code" -ge 200 ] && [ "$code" -lt 400 ]; then
    printf ', authenticated %s\n' "$code"
  else
    printf '\nFAIL: %s :%s authenticated request returned %s\n' "$name" "$port" "$code" >&2
    fail=1
  fi
}

# Ports follow hosts/trantor/services/policy.nix (features.net.caddy.vhosts).
check 8443 vane
check 8444 board
check 8445 pocket

if [ "$fail" -ne 0 ]; then
  printf '\nrollback: sudo nixos-rebuild switch --rollback\n' >&2
  exit 1
fi
printf 'check: LAN HTTPS entry point behaves\n'
