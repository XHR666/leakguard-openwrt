#!/bin/sh
# Install LeakGuard without AdGuard, Android, or any app payload.
set -eu
BASE=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }

cp "$BASE/leakguard" /usr/sbin/leakguard
chmod 0755 /usr/sbin/leakguard
mkdir -p /etc/leakguard
[ -f /etc/leakguard/allow_ips ] || : > /etc/leakguard/allow_ips
[ -f /etc/leakguard/block_ips ] || : > /etc/leakguard/block_ips
if [ ! -f /etc/leakguard.token ]; then
  head -c 32 /dev/urandom | md5sum | cut -d" " -f1 > /etc/leakguard.token
  chmod 600 /etc/leakguard.token
fi
if [ ! -f /etc/leakguard.conf ]; then
  cat > /etc/leakguard.conf <<'CONF'
WAN_IF=eth1
LAN_IF=br-lan
DNS_PORT=5353
CHECK_INTERVAL=10
GRACE_SECONDS=30
ALLOW_SECONDS=600
DRY_RUN=1
REQUIRE_PROXY=1
CONF
  chmod 600 /etc/leakguard.conf
fi
cp "$BASE/leakguard.init" /etc/init.d/leakguard
chmod 0755 /etc/init.d/leakguard
/etc/init.d/leakguard enable
mkdir -p /www/cgi-bin
cp "$BASE/leakguard-control.cgi" /www/cgi-bin/leakguard
chmod 0755 /www/cgi-bin/leakguard
echo "LeakGuard installed. DRY_RUN=1 by default; daemon not started."
echo "token: /etc/leakguard.token"
