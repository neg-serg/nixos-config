# Authenticated LAN SOCKS5 proxy (10810). The home router LAN can be on net1
# (static uplink) or net0 (DHCP while the 10G uplink is unplugged), so accept
# private sources on both wired LANs; wlan0, br0 and non-private sources stay
# closed.
iptables -A nixos-fw -i net0 -s 10.0.0.0/8 -p tcp --dport 10810 -j nixos-fw-accept
iptables -A nixos-fw -i net0 -s 172.16.0.0/12 -p tcp --dport 10810 -j nixos-fw-accept
iptables -A nixos-fw -i net0 -s 192.168.0.0/16 -p tcp --dport 10810 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 10.0.0.0/8 -p tcp --dport 10810 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 172.16.0.0/12 -p tcp --dport 10810 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 192.168.0.0/16 -p tcp --dport 10810 -j nixos-fw-accept

# LocalSend (53317/tcp+udp). Receiving has to work on *any* LAN — a phone
# hotspot, a friend's Wi-Fi, the venue network — so the port cannot live in
# interfaces.net1 (policy.nix), and it must not join the global lists either,
# which policy.nix clears on purpose. Accepting from private sources on every
# interface is "any LAN, never the internet"; outbound (sending files) needs no
# rule at all, because the stateful RELATED,ESTABLISHED accept covers replies.
iptables -A nixos-fw -s 10.0.0.0/8 -p tcp --dport 53317 -j nixos-fw-accept
iptables -A nixos-fw -s 172.16.0.0/12 -p tcp --dport 53317 -j nixos-fw-accept
iptables -A nixos-fw -s 192.168.0.0/16 -p tcp --dport 53317 -j nixos-fw-accept
iptables -A nixos-fw -s 10.0.0.0/8 -p udp --dport 53317 -j nixos-fw-accept
iptables -A nixos-fw -s 172.16.0.0/12 -p udp --dport 53317 -j nixos-fw-accept
iptables -A nixos-fw -s 192.168.0.0/16 -p udp --dport 53317 -j nixos-fw-accept

# Local VM control ports: QEMU forwards host 2222 -> guest 22 (ssh) and host
# 5900 -> guest 5900 (vnc). Restrict both to private sources on the
# trusted net1 uplink: VNC and SSH authentication are the second gate, not a
# reason to expose them to neighbours on an untrusted LAN.
iptables -A nixos-fw -i net1 -s 10.0.0.0/8 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 172.16.0.0/12 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 192.168.0.0/16 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 10.0.0.0/8 -p tcp --dport 5900 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 172.16.0.0/12 -p tcp --dport 5900 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 192.168.0.0/16 -p tcp --dport 5900 -j nixos-fw-accept

# FORWARD policy on the iptables backend. NixOS's nixos-filter-forward chain has
# no terminal DROP and FORWARD keeps default policy ACCEPT, so once ip_forward=1
# (NAT is enabled above) transit packets between interfaces bypass nixos-fw INPUT.
# Our own chain runs first (`-I FORWARD 1`) and is recreated cleanly on every
# firewall start so restarts never accumulate duplicate rules. Allowed: related
# replies, the declared br0 -> net1 NAT flow and intra-bridge traffic (in case
# br_netfilter is loaded); everything else IPv4 and all IPv6 transit are dropped.
iptables -w -t filter -D FORWARD -j sec-forward 2> /dev/null || true
iptables -w -t filter -F sec-forward 2> /dev/null || true
iptables -w -t filter -X sec-forward 2> /dev/null || true
iptables -w -t filter -N sec-forward
iptables -w -t filter -A sec-forward -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -w -t filter -A sec-forward -i br0 -o br0 -j ACCEPT
iptables -w -t filter -A sec-forward -i br0 -o net1 -j ACCEPT
iptables -w -t filter -A sec-forward -j DROP
iptables -w -t filter -I FORWARD 1 -j sec-forward

ip6tables -w -t filter -D FORWARD -j sec6-forward 2> /dev/null || true
ip6tables -w -t filter -F sec6-forward 2> /dev/null || true
ip6tables -w -t filter -X sec6-forward 2> /dev/null || true
ip6tables -w -t filter -N sec6-forward
ip6tables -w -t filter -A sec6-forward -j DROP
ip6tables -w -t filter -I FORWARD 1 -j sec6-forward

# (rule set above is applied at boot by firewall.service)
