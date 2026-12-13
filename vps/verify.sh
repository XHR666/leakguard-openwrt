#!/bin/sh
# Read-only local VPS checks. No credentials are printed.
set -eu
echo "== sing-box =="
systemctl is-active sing-box || true
sing-box check -c /etc/sing-box/config.json
echo "== listeners =="
ss -lntup 2>/dev/null | grep -E ':(443|8443)\b' || true
echo "== firewall =="
ufw status verbose | head -20
echo "== public IPv4 =="
curl -4 -sS --max-time 8 ifconfig.me; echo
echo "== IPv6 =="
sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || true
