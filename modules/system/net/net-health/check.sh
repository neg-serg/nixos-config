set -u

IP="@ip@"
PING="@ping@"
NFT="@nft@"
CURL="@curl@"
SYSTEMCTL="@systemctl@"
RESOLVECTL="@resolvectl@"
DIG="@dig@"
# Local hop the DNSSEC check asks for an AD bit (systemd-resolved drops it).
DNS_PROBE_HOST="@dnsProbeHost@"
DNS_PROBE_PORT="@dnsProbePort@"

STATE=/var/lib/net-health/state
RESULTS=/var/lib/net-health/results.$$
# Epoch of the last self-heal restart of zapret2 (rate limit for the
# both-probes-failed branch; an external block looks the same from here).
RESTART_STAMP=/var/lib/net-health/zapret2-restart
NTFY_URL="http://127.0.0.1:2586/net-health"

# Feature gates substituted at build time from the Nix config.
ZAPRET2=@zapret2Enabled@
RKN=@rknEnabled@
ADGUARD=@adguardEnabled@
# ntfy is optional (features.net.ntfy): keep the check the same, only skip
# the push when no local ntfy server is running.
NTFY=@ntfyEnabled@

# record a check result: rec <id> <PASS|FAIL>
rec() {
  echo "$1 $2" >> "$RESULTS"
}

# push to ntfy; a failing push is not a failure of the check itself
push() { # $1 = priority, $2 = message
  [ "$NTFY" = "true" ] || return 0
  $CURL -sS -m 5 -X POST -H "Title: net-health" -H "Priority: $1" -d "$2" "$NTFY_URL" > /dev/null 2>&1 || true
}

# zapret2 checks (re-runnable after self-heal)
zapret2_checks() {
  if $SYSTEMCTL is-active --quiet zapret2; then
    rec zapret2-active PASS
  else
    rec zapret2-active FAIL
  fi
  if $NFT list table inet zapret2 2> /dev/null | grep -q queue; then
    rec zapret2-nft PASS
  else
    rec zapret2-nft FAIL
  fi
  # Both probes are independent; they used to run sequentially with a 10 s timeout each:
  # with youtube unreachable the check stretched to 20 s. Now we run
  # them in parallel with a short timeout — the worst case is ~5 s.
  tcp_out="$RESULTS.tcp"
  quic_out="$RESULTS.quic"
  $CURL -4 -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 5 \
    https://www.youtube.com/ > "$tcp_out" 2> /dev/null &
  $CURL --http3 -sS -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 5 \
    https://www.youtube.com/ > "$quic_out" 2> /dev/null &
  wait
  if [ "$(< "$tcp_out")" = "200" ]; then
    rec zapret2-tcp PASS
  else
    rec zapret2-tcp FAIL
  fi
  if [ "$(< "$quic_out")" = "200" ]; then
    rec zapret2-quic PASS
  else
    rec zapret2-quic FAIL
  fi
  rm -f "$tcp_out" "$quic_out"
}

: > "$RESULTS"

# --- checks ---
if $IP route show default | grep -q .; then rec route-default PASS; else rec route-default FAIL; fi
if
  dev=$($IP route show default | awk 'NR==1{print $5}')
  [ -n "$dev" ] && $IP link show "$dev" | grep -q "state UP"
then rec uplink-up PASS; else rec uplink-up FAIL; fi
if
  gw=$($IP route show default | awk 'NR==1{print $3}')
  [ -n "$gw" ] && $PING -c1 -W2 -q "$gw" > /dev/null 2>&1
then rec gateway-ping PASS; else rec gateway-ping FAIL; fi
if $SYSTEMCTL is-active --quiet systemd-resolved; then rec dns-resolved PASS; else rec dns-resolved FAIL; fi
if $SYSTEMCTL is-active --quiet unbound; then rec dns-unbound PASS; else rec dns-unbound FAIL; fi
if [ "$ADGUARD" = "true" ]; then
  if $SYSTEMCTL is-active --quiet adguardhome; then rec dns-adguardhome PASS; else rec dns-adguardhome FAIL; fi
fi
if getent ahostsv4 example.com | grep -q .; then rec dns-resolve PASS; else rec dns-resolve FAIL; fi
# resolv.conf must still be the resolved stub. /etc/resolv.conf is a symlink
# into /run, and a hand edit aimed at "fixing DNS" writes through it into
# resolved's generated stub-resolv.conf, silently sending every client straight
# to the upstream in the edit and past AdGuardHome/Unbound. It stays broken
# until resolved is restarted, so it is worth a check of its own.
if $SYSTEMCTL is-active --quiet systemd-resolved; then
  if grep -q '^nameserver 127\.0\.0\.53$' /etc/resolv.conf; then
    rec dns-resolvconf PASS
  else
    rec dns-resolvconf FAIL
  fi
fi
# DNSSEC. Through the stub the only observable is that a knowingly broken
# signature fails, which is what the second branch tests — but on a host with
# AdGuardHome in front of Unbound the better evidence is the AD bit on a signed
# answer from that hop: systemd-resolved runs with DNSSEC=no and strips the
# bit, so the stub can never show it. Asking the hop directly also keeps the
# five-minute timer off an external knowingly-broken domain.
if [ "$ADGUARD" = "true" ]; then
  if $DIG "@$DNS_PROBE_HOST" -p "$DNS_PROBE_PORT" +dnssec +time=3 +tries=1 cloudflare.com A 2> /dev/null | grep -q 'flags:.* ad'; then
    rec dns-dnssec PASS
  else
    rec dns-dnssec FAIL
  fi
elif $RESOLVECTL query cloudflare.com > /dev/null 2>&1 && ! $RESOLVECTL query dnssec-failed.org > /dev/null 2>&1; then
  rec dns-dnssec PASS
else
  rec dns-dnssec FAIL
fi
if [ "$ZAPRET2" = "true" ]; then
  zapret2_checks
fi
if $NFT list chain ip filter INPUT 2> /dev/null | grep -q nixos-fw; then rec fw-input PASS; else rec fw-input FAIL; fi

# --- self-heal: zapret2 stack only ---
# Restart re-runs ExecStartPre (preflight + nft table reset + nft -f),
# so it fixes both the service and the nft rules.
if [ "$ZAPRET2" = "true" ] && grep -q 'zapret2-active FAIL\|zapret2-nft FAIL' "$RESULTS"; then
  echo "[net-health] self-heal: restarting zapret2"
  $SYSTEMCTL restart zapret2
  sleep 2
  # replace the previous zapret2 results with a fresh run
  grep -v '^zapret2-' "$RESULTS" > "$RESULTS.tmp"
  mv "$RESULTS.tmp" "$RESULTS"
  zapret2_checks
elif
  [ "$ZAPRET2" = "true" ] \
    && grep -qx 'zapret2-tcp FAIL' "$RESULTS" \
    && grep -qx 'zapret2-quic FAIL' "$RESULTS" \
    && grep -qx 'zapret2-tcp' "$STATE" 2> /dev/null \
    && grep -qx 'zapret2-quic' "$STATE" 2> /dev/null
then
  # Both probes have failed on two consecutive runs while the service and its
  # nft table look healthy. That is the stale-nfqueue shape: the unit rebuilds
  # the table from scratch on start (delete + nft -f), so a table recreated
  # behind nfqws's back leaves every rule with `bypass` and no listener, and
  # traffic passes without desync while all the existing checks stay green.
  # A restart re-binds the queue. An external block looks identical from here,
  # hence the hourly cap on restarts.
  now=$(date +%s)
  last=0
  [ -f "$RESTART_STAMP" ] && last=$(cat "$RESTART_STAMP" 2> /dev/null || echo 0)
  if [ $((now - last)) -ge 3600 ]; then
    echo "[net-health] self-heal: restarting zapret2 (both probes failed twice)"
    echo "$now" > "$RESTART_STAMP"
    $SYSTEMCTL restart zapret2
    sleep 2
    grep -v '^zapret2-' "$RESULTS" > "$RESULTS.tmp"
    mv "$RESULTS.tmp" "$RESULTS"
    zapret2_checks
  fi
fi

# rkn hostlist missing/empty -> refetch (applied to zapret2 on its restart)
if [ "$RKN" = "true" ] && [ ! -s /var/lib/rkn/domains/domains_all.txt ]; then
  echo "[net-health] self-heal: rkn hostlist missing, refetching"
  $SYSTEMCTL start rkn-domains-fetch
  sleep 1
fi

# --- state diff: journald + ntfy push only on transitions ---
failing_old=""
if [ -f "$STATE" ]; then
  failing_old=$(cat "$STATE")
fi
failing_new=$(grep ' FAIL$' "$RESULTS" | sed 's/ FAIL$//')

# new failures -> FAIL push
if [ -n "$failing_new" ]; then
  printf '%s\n' "$failing_new" | while IFS= read -r id; do
    if ! printf '%s\n' "$failing_old" | grep -Fqx "$id"; then
      msg="[net-health] FAIL $id"
      echo "$msg"
      push high "$msg"
    fi
  done
fi

# cleared failures -> RECOVERED push
if [ -n "$failing_old" ]; then
  printf '%s\n' "$failing_old" | while IFS= read -r id; do
    if ! printf '%s\n' "$failing_new" | grep -Fqx "$id"; then
      msg="[net-health] RECOVERED $id"
      echo "$msg"
      push default "$msg"
    fi
  done
fi

# persist the new failing set
printf '%s\n' "$failing_new" > "$STATE"

ok=$(grep -c ' PASS$' "$RESULTS")
bad=$(grep -c ' FAIL$' "$RESULTS")
echo "[net-health] summary: $ok ok, $bad fail"

rm -f "$RESULTS"
