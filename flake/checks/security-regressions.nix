{
  pkgs,
  mkScriptCheck,
  inputs,
  ...
}:
# ── security regression gates ─────────────────────────────────────
# The static half: firewall scope and the argv/queue contracts of the
# notification helpers. These hold in every generation, so they are ungated.

# The generated-script half lives in "security-regressions-rollout": it
# exercises the real watcher and the root switch script with only their
# network/privileged edges stubbed. Missing state may check and build, but must
# never reach systemctl; an exact match with the running toplevel is the one
# safe way to bootstrap. The same gate pins the root-owned agent lock,
# unprivileged Telegram queue reads and the net0/net1-only RFC1918 proxy
# exceptions.

mkScriptCheck "security-regressions" [ pkgs.gnugrep ] ''
  fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

  firewall=${../../files/net/firewall-extra.sh}
  unscoped_proxy=$(grep 'dport 10810' "$firewall" | grep -vE -- '-i (net0|net1)' || true)
  [ -z "$unscoped_proxy" ] || fail "proxy firewall rule outside net0/net1: $unscoped_proxy"
  for iface in net0 net1; do
    grep -q -- "-i $iface .*--dport 10810" "$firewall" \
      || fail "proxy firewall rule for $iface is missing"
  done
  unscoped_vm=$(grep -E 'dport (2222|5900)' "$firewall" | grep -v -- '-i net1' || true)
  [ -z "$unscoped_vm" ] || fail "VM firewall rule without net1: $unscoped_vm"
  if grep 'dport 53317' "$firewall" | grep -q -- '-i net1'; then
    fail "LocalSend must remain available on any LAN"
  fi

  grep -q 'upnp = "disabled";' ${../../modules/servers/sunshine/default.nix} \
    || fail "Sunshine UPnP must stay disabled (no WAN port mapping via router)"

  # FORWARD policy: run firewall-extra.sh twice against stubbed iptables to
  # verify our FORWARD chains are rebuilt cleanly, end with DROP, and are
  # inserted at position 1 ahead of nixos-filter-forward.
  mkdir -p "$TMPDIR/fw-bin" "$TMPDIR/fw-log"
  for tool in iptables ip6tables; do
    printf '#!%s\nprintf "%%s\\n" "$*" >> "$FWLOG_DIR/%s.log"\nexit 0\n' "${pkgs.bash}/bin/bash" "$tool" > "$TMPDIR/fw-bin/$tool"
    chmod +x "$TMPDIR/fw-bin/$tool"
  done
  export FWLOG_DIR="$TMPDIR/fw-log"
  PATH="$TMPDIR/fw-bin:$PATH" bash "$firewall"
  PATH="$TMPDIR/fw-bin:$PATH" bash "$firewall"
  last4="" last6="" ins4=0 ins6=0
  while IFS= read -r line; do
    case "$line" in
      *"-A sec-forward "*) last4="$line" ;;
      *"-I FORWARD 1 -j sec-forward"*) ins4=$((ins4 + 1)) ;;
    esac
  done < "$FWLOG_DIR/iptables.log"
  while IFS= read -r line; do
    case "$line" in
      *"-A sec6-forward "*) last6="$line" ;;
      *"-I FORWARD 1 -j sec6-forward"*) ins6=$((ins6 + 1)) ;;
    esac
  done < "$FWLOG_DIR/ip6tables.log"
  [ "$last4" = "-w -t filter -A sec-forward -j DROP" ] \
    || fail "IPv4 forward chain does not end in DROP: $last4"
  [ "$last6" = "-w -t filter -A sec6-forward -j DROP" ] \
    || fail "IPv6 forward chain does not end in DROP: $last6"
  [ "$ins4" -eq 2 ] && [ "$ins6" -eq 2 ] \
    || fail "forward chain insertion must run once per firewall start (got $ins4/$ins6)"
  unset FWLOG_DIR

  # The sender is the Rust binary in the telegram-notify input: the token
  # config goes to curl on stdin (-K -) and the body through a temporary file
  # (text@PATH), so a regression that puts either back into argv is caught here
  # the same way the shell version was.
  telegram=${inputs.telegram-notify}/src/send.rs
  minibbs=${../../modules/servers/minibbs/default.nix}
  rollout=${../../modules/user/nix-maid/sys/user-services/rollout-watch.nix}
  agent=${../../modules/security/agent-switch.nix}
  grep -q -- '"-K"' "$telegram" || fail "telegram-send no longer reads the token config from stdin"
  grep -q 'text@' "$telegram" || fail "telegram-send no longer passes the body by file"
  if grep -nE 'data-urlencode", "text=' "$telegram"; then
    fail "Telegram credential or body returned to curl argv"
  fi
  if grep -nE 'TELEGRAM_SEND_PLAIN=1 "\$SEND" "\$msg"|"\$SEND" "\$1"|telegram\.sender\} "' \
    ${../../hosts/trantor/notify/digest.sh} \
    ${../../hosts/trantor/notify/netops-vpn-watch.sh} \
    ${../../hosts/trantor/services/telegram-units.nix}; then
    fail "an internal Telegram caller returned to message argv instead of --stdin"
  fi
  if grep -nE -- '--arg t "\$body"|Authorization: Bearer \$token|-d "\$payload"' "$minibbs"; then
    fail "Minibbs credential or body returned to process argv"
  fi
  if grep -nE '^[[:space:]]*(head|tail).*"\$msg"|"\$sender" "\$title"' "$rollout"; then
    fail "Telegram drain reopened a queue file as root or used message argv"
  fi
  grep -q 'setpriv --reuid "\$queue_user"' "$rollout" || fail "queue reader does not drop root"

  if grep -q 'exec 9> "\$work/lock"' "$agent"; then
    fail "agent lock followed a symlinkable path in the user-owned work directory"
  fi
  grep -q '/run/nixos-agent-rollout.lock' "$agent" || fail "root-owned agent lock path is missing"

  # TPM sudo must trust only its dedicated key file and never the ordinary SSH
  # login keys; the feature must stay off by default.
  tpm=${../../modules/security/tpm-sudo.nix}
  feature_security=${../../modules/features/security.nix}
  grep -q 'tpm_sudo_authorized_keys.d/%u' "$tpm" \
    || fail "tpm-sudo no longer uses the dedicated authorized-keys path"
  if grep -q '/etc/ssh/authorized_keys.d/%u' "$tpm"; then
    fail "tpm-sudo trusts the ordinary SSH login keys"
  fi
  grep -q 'authorizedKeysFiles = lib.mkForce' "$tpm" \
    || fail "tpm-sudo no longer forces its dedicated authorizedKeysFiles list"
  grep -q 'builtins.any (key: builtins.elem key loginKeys)' "$tpm" \
    || fail "tpm-sudo no longer rejects ordinary SSH login keys"
  grep -Eq 'agentSwitch\.enable = mkBool .* false;' "$feature_security" \
    || fail "agentSwitch must default to false"

  echo "check: firewall, notification, queue and sudo security regressions OK"
''
