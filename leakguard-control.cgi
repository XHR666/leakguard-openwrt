#!/bin/sh
# Standalone LeakGuard control endpoint. No AdGuard, Android or app code.
umask 077
TOKEN_FILE=${LEAKGUARD_TOKEN_FILE:-/etc/leakguard.token}
STATUS_FILE=${LEAKGUARD_STATUS_FILE:-/tmp/leakguard/status.json}
BIN=${LEAKGUARD_BIN:-/usr/sbin/leakguard}
TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null | tr -d '\r\n' || true)
[ -n "$TOKEN" ] || { printf 'Content-Type: application/json\r\n\r\n{"ok":false,"error":"no token"}\n'; exit 0; }

echo 'Content-Type: application/json'
echo 'Cache-Control: no-store'
echo
urldecode() {
  printf '%s' "$1" | awk '
    BEGIN { for (i = 0; i < 16; i++) h[substr("0123456789abcdef", i+1, 1)] = i }
    {
      s = $0; gsub(/\+/, " ", s); out = ""
      while (match(s, /%[0-9A-Fa-f][0-9A-Fa-f]/)) {
        out = out substr(s, 1, RSTART - 1)
        hex = tolower(substr(s, RSTART + 1, 2))
        val = h[substr(hex, 1, 1)] * 16 + h[substr(hex, 2, 1)]
        if (val > 0) out = out sprintf("%c", val)
        s = substr(s, RSTART + 3)
      }
      print out s
    }
  '
}
q() { urldecode "$(printf '%s\n' "${QUERY_STRING:-}" | tr '&' '\n' | sed -n "s/^$1=//p" | head -1)"; }

# Prefer Authorization: Bearer <token> or X-OC-Token header; accept ?t=<token> fallback
req_token=""
if [ -n "${HTTP_AUTHORIZATION:-}" ]; then
  case "$HTTP_AUTHORIZATION" in
    Bearer\ *|bearer\ *) req_token=$(printf '%s' "$HTTP_AUTHORIZATION" | sed 's/^[Bb]earer[[:space:]]*//' | tr -d '\r\n') ;;
  esac
fi
[ -n "$req_token" ] || req_token=$(printf '%s' "${HTTP_X_OC_TOKEN:-}" | tr -d '\r\n')
[ -n "$req_token" ] || req_token=$(q t)
[ "$req_token" = "$TOKEN" ] || { printf '{"ok":false,"error":"bad token","code":"AUTH_FAILED"}\n'; exit 0; }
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
