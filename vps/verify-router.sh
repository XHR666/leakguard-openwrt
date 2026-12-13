#!/bin/sh
# Read-only-ish end-to-end checks for a Mihomo/OpenClash router.
# It selects a source and restores the previous selection.
#
# Required env:
#   CLASH_API=http://127.0.0.1:9090
#   CLASH_SECRET=...
#   PROXY_URL=http://127.0.0.1:7890
#   VPS_IP=203.0.113.10
# Optional:
#   PROXY_USER/PROXY_PASS, VPS_SOURCE=VPS-Select,
#   MAIN_GROUP=Main-Select, AI_GROUP=AI-VPS-Select
set -eu
: "${CLASH_API:?set CLASH_API}"
: "${CLASH_SECRET:?set CLASH_SECRET}"
: "${PROXY_URL:?set PROXY_URL}"
: "${VPS_IP:?set VPS_IP}"
VPS_SOURCE=${VPS_SOURCE:-VPS-Select}
MAIN_GROUP=${MAIN_GROUP:-Main-Select}
AI_GROUP=${AI_GROUP:-AI-VPS-Select}
AUTH="Authorization: Bearer $CLASH_SECRET"
UAUTH=""
[ -z "${PROXY_USER:-}" ] || UAUTH="-U $PROXY_USER:${PROXY_PASS:-}"

api() { curl -fsS -m 8 -H "$AUTH" "$CLASH_API$1"; }
proxy_curl() { curl -fsS -m 15 -x "$PROXY_URL" $UAUTH "$1"; }

echo "== groups =="
api "/proxies/$MAIN_GROUP" >/dev/null
api "/proxies/$AI_GROUP" >/dev/null
echo "groups present: $MAIN_GROUP, $AI_GROUP"

old=$(api "/proxies/$MAIN_GROUP" | sed -n 's/.*"now":"\([^"]*\)".*/\1/p' | head -1)
trap 'api_restore' EXIT
api_restore() {
  [ -n "${old:-}" ] && [ "$old" != "null" ] || return 0
  curl -fsS -m 8 -X PUT -H "$AUTH" -H 'Content-Type: application/json' \
    --data "{\"name\":\"$old\"}" "$CLASH_API/proxies/$MAIN_GROUP" >/dev/null 2>&1 || true
}

echo "== switch main to $VPS_SOURCE =="
curl -fsS -m 8 -X PUT -H "$AUTH" -H 'Content-Type: application/json' \
  --data "{\"name\":\"$VPS_SOURCE\"}" "$CLASH_API/proxies/$MAIN_GROUP" >/dev/null
sleep 1
got=$(proxy_curl https://ifconfig.me | tr -d '\r\n')
[ "$got" = "$VPS_IP" ] || { echo "FAIL: egress=$got expected=$VPS_IP" >&2; exit 1; }
echo "ok: source egress=$got"

echo "== AI route =="
trace=$(proxy_curl https://chatgpt.com/cdn-cgi/trace)
ai_ip=$(printf '%s\n' "$trace" | sed -n 's/^ip=//p' | head -1)
[ -n "$ai_ip" ] || { echo "FAIL: no AI trace IP" >&2; exit 1; }
[ "$ai_ip" = "$VPS_IP" ] || { echo "FAIL: AI egress=$ai_ip expected=$VPS_IP" >&2; exit 1; }
echo "ok: AI egress=$ai_ip"
echo "verify-router: PASS (selection restored to $old)"
