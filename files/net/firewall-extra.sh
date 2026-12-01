# The LAN proxy belongs to the trusted uplink only. RFC1918 source filtering
# alone would also admit neighbours on net0 and other untrusted LANs.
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

# VM remote control (tc-helper): QEMU forwards host 2222 -> guest 22 (ssh) and
# host 5900 -> guest 5900 (wayvnc). Restrict both to private sources on the
# trusted net1 uplink: VNC and SSH authentication are the second gate, not a
# reason to expose them to neighbours on an untrusted LAN.
iptables -A nixos-fw -i net1 -s 10.0.0.0/8 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 172.16.0.0/12 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 192.168.0.0/16 -p tcp --dport 2222 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 10.0.0.0/8 -p tcp --dport 5900 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 172.16.0.0/12 -p tcp --dport 5900 -j nixos-fw-accept
iptables -A nixos-fw -i net1 -s 192.168.0.0/16 -p tcp --dport 5900 -j nixos-fw-accept

# (rule set above is applied at boot by firewall.service)
