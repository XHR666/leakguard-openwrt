#!/bin/sh
set -eu
[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
/usr/sbin/leakguard stop 2>/dev/null || true
/etc/init.d/leakguard disable 2>/dev/null || true
rm -f /usr/sbin/leakguard /etc/init.d/leakguard /www/cgi-bin/leakguard /www-control/cgi-bin/leakguard
rm -f /www/luci-static/resources/view/leakguard/overview.js
rm -f /usr/share/luci/menu.d/luci-app-leakguard.json
rm -f /usr/share/rpcd/acl.d/luci-app-leakguard.json
rm -f /tmp/luci-indexcache /tmp/luci-indexcache.json
echo "removed binaries/API/LuCI page; /etc/leakguard.conf and lists are preserved."
