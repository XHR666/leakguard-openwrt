#!/bin/sh
# Standalone LeakGuard control endpoint. No AdGuard, Android or app code.
TOKEN_FILE=${LEAKGUARD_TOKEN_FILE:-/etc/leakguard.token}
STATUS_FILE=${LEAKGUARD_STATUS_FILE:-/tmp/leakguard/status.json}
BIN=${LEAKGUARD_BIN:-/usr/sbin/leakguard}
TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null || true)
[ -n "$TOKEN" ] || { printf '{"ok":false,"error":"no token"}\n'; exit 0; }

echo 'Content-Type: application/json'
echo 'Cache-Control: no-store'
echo 'Access-Control-Allow-Origin: *'
echo
urldecode() {
  printf '%s' "$1" | sed 's/+/ /g; s/%2C/,/g; s/%2c/,/g; s/%3A/:/g; s/%3a/:/g; s/%2F/\//g; s/%2f/\//g; s/%2E/./g; s/%2e/./g; s/%2D/-/g; s/%2d/-/g; s/%5F/_/g; s/%5f/_/g; s/%20/ /g'
}
q() { urldecode "$(printf '%s\n' "$QUERY_STRING" | tr '&' '\n' | sed -n "s/^$1=//p" | head -1)"; }
[ "$(q t)" = "$TOKEN" ] || { printf '{"ok":false,"error":"bad token"}\n'; exit 0; }
action=$(q action)
case "$action" in
  status)
    [ -f "$STATUS_FILE" ] && cat "$STATUS_FILE" || printf '{"ok":true,"leak_state":"UNKNOWN","blocked":false,"recoverable":false,"egress_ip":"","egress_loc":"","dns_ip":"","dns_geo":"","mismatch":false,"mismatch_count":0,"rx_bps":0,"tx_bps":0,"proxy_source":"unknown","proxy_source_label":"未知","proxy_chain":"","proxy_node":"","proxy_type":""}\n'
    ;;
  check|allow|block|direct)
    cmd="$action"
    mkdir -p /tmp/leakguard
    "$BIN" "$cmd" >/tmp/leakguard/ui-cmd.out 2>&1
    rc=$?
    sleep 0.3
    if [ -f "$STATUS_FILE" ]; then st=$(cat "$STATUS_FILE" 2>/dev/null); else st='{}'; fi
    [ -n "$st" ] || st='{}'
    verified=true
    case "$cmd" in
      block) printf '%s' "$st" | grep -q '"blocked":true' || verified=false ;;
      allow) printf '%s' "$st" | grep -q '"blocked":false' || verified=false ;;
      check) : ;;
    esac
    printf '%s action=%s rc=%s verified=%s\n' "$(date -Is)" "$cmd" "$rc" "$verified" >> /tmp/leakguard/ui-actions.log
    if [ "$rc" -ne 0 ]; then
      printf '{"ok":false,"error":"%s failed","action":"%s","rc":%s,"verified":false,"status":%s}\n' "$cmd" "$cmd" "$rc" "$st"
    else
      printf '{"ok":true,"action":"%s","rc":%s,"verified":%s,"status":%s}\n' "$cmd" "$rc" "$verified" "$st"
    fi
    ;;
  lg_get)
    printf '{"ok":true,"allow_ips":['
    first=1
    [ -f /etc/leakguard/allow_ips ] && while read -r x; do
      [ -n "$x" ] || continue; [ "$first" -eq 1 ] || printf ','; first=0; printf '"%s"' "$x"
    done < /etc/leakguard/allow_ips
    printf '],"block_ips":['
    first=1
    [ -f /etc/leakguard/block_ips ] && while read -r x; do
      [ -n "$x" ] || continue; [ "$first" -eq 1 ] || printf ','; first=0; printf '"%s"' "$x"
    done < /etc/leakguard/block_ips
    printf '],"leases":['
    first=1
    [ -f /tmp/dhcp.leases ] && while read -r exp mac ip host rest; do
      [ -n "$ip" ] || continue
      host=$(printf '%s' "$host" | tr -d '"\\' | cut -c1-64)
      [ "$first" -eq 1 ] || printf ','; first=0
      printf '{"ip":"%s","mac":"%s","host":"%s"}' "$ip" "$mac" "$host"
    done < /tmp/dhcp.leases
    printf ']}\n'
    ;;
  lg_set)
    mkdir -p /etc/leakguard
    write_ips() {
      f=$1; csv=$2; : > "$f"
      oldifs=$IFS; IFS=','
      for item in $csv; do
        item=$(printf '%s' "$item" | tr -d ' ')
        case "$item" in ''|*[!0-9A-Fa-f:.]*) continue;; esac
        printf '%s\n' "$item" >> "$f"
      done
      IFS=$oldifs
    }
    write_ips /etc/leakguard/allow_ips "$(q allow_ips)"
    write_ips /etc/leakguard/block_ips "$(q block_ips)"
    "$BIN" apply >/dev/null 2>&1 || true
    sleep 0.2
    if [ -f "$STATUS_FILE" ]; then st=$(cat "$STATUS_FILE" 2>/dev/null); else st='{}'; fi
    [ -n "$st" ] || st='{}'
    printf '{"ok":true,"action":"lg_set","status":%s}\n' "$st"
    ;;
  *) printf '{"ok":false,"error":"unknown action"}\n' ;;
esac
