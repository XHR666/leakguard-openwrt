#!/bin/sh
set -eu
[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
/usr/sbin/leakguard stop 2>/dev/null || true
/etc/init.d/leakguard disable 2>/dev/null || true
rm -f /usr/sbin/leakguard /etc/init.d/leakguard /www/cgi-bin/leakguard /www-control/cgi-bin/leakguard
echo "removed binaries/API; /etc/leakguard.conf and lists are preserved."
