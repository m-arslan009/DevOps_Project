#!/bin/bash
# Bootstrap a dedicated Amazon Linux 2023 NAT instance. Application instances use their own launch template.
set -euo pipefail
umask 027

dnf install -y nftables

cat > /etc/sysctl.d/90-taskboard-nat.conf <<'EOF'
net.ipv4.ip_forward = 1
EOF
sysctl -p /etc/sysctl.d/90-taskboard-nat.conf

cat > /usr/local/sbin/taskboard-nat-rules <<'EOF'
#!/bin/bash
set -euo pipefail

uplink=$(ip -4 route show default | awk 'NR == 1 { print $5 }')
if [[ ! "$uplink" =~ ^[a-zA-Z0-9_.-]+$ ]]; then
  printf 'Could not identify the NAT uplink.\n' >&2
  exit 1
fi

rules=$(mktemp)
trap 'rm -f "$rules"' EXIT
if nft list table ip taskboard_nat >/dev/null 2>&1; then
  printf '%s\n' 'delete table ip taskboard_nat' >> "$rules"
fi

cat >> "$rules" <<RULES
table ip taskboard_nat {
  chain forwarding {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    ip saddr { 10.0.11.0/24, 10.0.12.0/24 } oifname "$uplink" tcp dport 443 accept
  }

  chain source_nat {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr { 10.0.11.0/24, 10.0.12.0/24 } oifname "$uplink" tcp dport 443 masquerade
  }
}
RULES

nft --check --file "$rules"
nft --file "$rules"
EOF
chmod 0750 /usr/local/sbin/taskboard-nat-rules

cat > /etc/systemd/system/taskboard-nat.service <<'EOF'
[Unit]
Description=TaskBoard IPv4 egress forwarding
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/taskboard-nat-rules
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable taskboard-nat.service
systemctl restart taskboard-nat.service
systemctl is-active taskboard-nat.service
