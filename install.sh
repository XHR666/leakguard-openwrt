#!/bin/sh
# Install LeakGuard without AdGuard, Android, or any app payload.
set -eu
umask 077
BASE=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
for c in uci nft curl jsonfilter dig; do
  command -v "$c" >/dev/null 2>&1 || echo "warning: $c not found; install the documented dependency" >&2
done
START=0
[ "${1:-}" = "--start" ] && START=1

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
  DET_WAN=$(uci -q get network.wan.device 2>/dev/null || ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
  [ -n "$DET_WAN" ] || DET_WAN="eth1"
  DET_LAN=$(uci -q get network.lan.device 2>/dev/null || echo "br-lan")
  [ -n "$DET_LAN" ] || DET_LAN="br-lan"
  cat > /etc/leakguard.conf <<CONF
WAN_IF=$DET_WAN
LAN_IF=$DET_LAN
AWG_IF=awgtest
AWG_DNS=10.0.0.1
DNS_PORT=5353
CHECK_INTERVAL=10
GRACE_SECONDS=30
ALLOW_SECONDS=600
DRY_RUN=1
AUTO_BLOCK=1
REQUIRE_PROXY=1
CONF
  chmod 600 /etc/leakguard.conf
fi
cp "$BASE/leakguard.init" /etc/init.d/leakguard
chmod 0755 /etc/init.d/leakguard
/etc/init.d/leakguard enable

# uhttpd document root differs between builds (/www or /www-control).
UHTTPD_HOME=$(uci -q get uhttpd.main.home 2>/dev/null || true)
[ -n "$UHTTPD_HOME" ] || UHTTPD_HOME=/www
[ -d "$UHTTPD_HOME" ] || UHTTPD_HOME=/www
mkdir -p "$UHTTPD_HOME/cgi-bin"
cp "$BASE/leakguard-control.cgi" "$UHTTPD_HOME/cgi-bin/leakguard"
chmod 0755 "$UHTTPD_HOME/cgi-bin/leakguard"

# LuCI page (OpenWrt 21.02+ LuCI JS). It is optional but recommended.
LUCI_BASE="$BASE/luci-app-leakguard"
if [ -d "$LUCI_BASE" ] && [ -d /www/luci-static/resources ]; then
  mkdir -p /www/luci-static/resources/view/leakguard
  mkdir -p /usr/share/luci/menu.d /usr/share/rpcd/acl.d
  cp "$LUCI_BASE/htdocs/luci-static/resources/view/leakguard/overview.js" \
     /www/luci-static/resources/view/leakguard/overview.js
  cp "$LUCI_BASE/root/usr/share/luci/menu.d/luci-app-leakguard.json" \
     /usr/share/luci/menu.d/luci-app-leakguard.json
  cp "$LUCI_BASE/root/usr/share/rpcd/acl.d/luci-app-leakguard.json" \
     /usr/share/rpcd/acl.d/luci-app-leakguard.json
  rm -f /tmp/luci-indexcache /tmp/luci-indexcache.json
  [ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1 || true
fi

if [ "$START" = "1" ]; then
  /etc/init.d/leakguard start >/dev/null 2>&1 || true
fi
echo "LeakGuard installed. DRY_RUN=1 by default."
echo "control file: $UHTTPD_HOME/cgi-bin/leakguard"
echo "control URL:  http://<router>/cgi-bin/leakguard"
echo "token: /etc/leakguard.token (0600)"
echo "daemon: $([ "$START" = "1" ] && echo started || echo not-started)"
echo "next: inspect /tmp/leakguard/leakguard.log before setting DRY_RUN=0." 
