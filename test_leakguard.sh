#!/bin/sh
# Offline state-machine test for router/leakguard. No router, no nft, no network.
set -eu
BASE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/state"
export LEAKGUARD_CONF="$TMP/leakguard.conf"
export LEAKGUARD_STATE_DIR="$TMP/state"
export PATH="$BIN:$PATH"
export NFT_LOG="$TMP/nft.log"
export CURL_MODE="${CURL_MODE:-mismatch}"
: > "$NFT_LOG"

cat > "$LEAKGUARD_CONF" <<EOF
WAN_IF=eth0
LAN_IF=br-lan
DNS_PORT=5353
CHECK_INTERVAL=1
GRACE_SECONDS=0
ALLOW_SECONDS=30
DRY_RUN=0
EOF

cat > "$BIN/curl" <<'EOF'
#!/bin/sh
case "$*" in
  *cdn-cgi/trace*) printf 'ip=1.2.3.4\nloc=SG\n' ;;
  *ip-api.com/json/*)
    if [ "${CURL_MODE:-mismatch}" = "match" ]; then echo '{"countryCode":"SG"}'; else echo '{"countryCode":"TW"}'; fi ;;
  *edns.ip-api.com/json*)
    if [ "${CURL_MODE:-mismatch}" = "match" ]; then echo '{"dns":{"ip":"5.6.7.8","geo":"Singapore"}}'; else echo '{"dns":{"ip":"5.6.7.8","geo":"Taiwan"}}'; fi ;;
  *api.ipify.org*) echo 1.2.3.4 ;;
  *) echo "" ;;
esac
EOF
cat > "$BIN/dig" <<'EOF'
#!/bin/sh
echo 5.6.7.8
EOF
cat > "$BIN/jsonfilter" <<'EOF'
#!/bin/sh
cat >/dev/null
case "$*" in
  *dns.ip*) echo 5.6.7.8 ;;
  *dns.geo*)
    if [ "${CURL_MODE:-mismatch}" = "match" ]; then echo Singapore; else echo Taiwan; fi ;;
  *countryCode*)
    if [ "${CURL_MODE:-mismatch}" = "match" ]; then echo SG; else echo TW; fi ;;
  *) echo "" ;;
esac
EOF
cat > "$BIN/nft" <<'EOF'
#!/bin/sh
echo "$*" >> "$NFT_LOG"
exit 0
EOF
chmod 0755 "$BIN/curl" "$BIN/dig" "$BIN/jsonfilter" "$BIN/nft"

python3 - "$BASE/leakguard" "$TMP/state/status.json" <<'PY'
import json, subprocess, sys, os
script, status_path = sys.argv[1], sys.argv[2]
def check():
    subprocess.run(['/bin/sh', script, 'check'], check=True, stdout=subprocess.DEVNULL)
def status():
    with open(status_path) as f: return json.load(f)
def expect(cond, msg):
    if not cond: raise SystemExit('FAIL: ' + msg)
    print('ok:', msg)

check()
expect(status()['leak_state'] == 'MISMATCH', 'first mismatch is MISMATCH, not silent OK')
check()
s = status()
expect(s['leak_state'] == 'BLOCKED', 'second mismatch blocks with GRACE=0')
expect(s['blocked'] is True, 'blocked flag true')
expect(open(os.environ['NFT_LOG']).read().count('add table inet leakguard') >= 1, 'nft table requested')

subprocess.run(['/bin/sh', script, 'allow'], check=True, stdout=subprocess.DEVNULL)
s = status()
expect(s['blocked'] is False, 'allow removes blocked flag')
expect(s['leak_state'] == 'ALLOWED', 'allow state')
expect('delete table inet leakguard' in open(os.environ['NFT_LOG']).read(), 'nft table deleted')

os.environ['CURL_MODE'] = 'match'
for _ in range(3):
    check()
s = status()
expect(s['mismatch'] is False, 'matched observations clear mismatch')
expect(s['blocked'] is False, 'matched observations do not re-block')
expect(s['leak_state'] in ('OK', 'ALLOWED'), 'matched state is OK/ALLOWED')

subprocess.run(['/bin/sh', script, 'block'], check=True, stdout=subprocess.DEVNULL)
s = status()
expect(s['blocked'] is True and s['leak_state'] == 'BLOCKED', 'manual block reflected immediately')

os.environ['CURL_MODE'] = 'match'
for _ in range(3):
    check()
s = status()
expect(s['blocked'] is True, 'manual block remains until allow')
expect(s['recoverable'] is True, 'recoverable after 3 matched checks')
print('ALL LEAKGUARD STATE TESTS PASSED')
PY

# Dry-run must never create an nft table or claim blocked.
export CURL_MODE=mismatch
export LEAKGUARD_STATE_DIR="$TMP/state-dry"
export LEAKGUARD_CONF="$TMP/leakguard-dry.conf"
mkdir -p "$LEAKGUARD_STATE_DIR"
cat > "$LEAKGUARD_CONF" <<EOF
WAN_IF=eth0
LAN_IF=br-lan
DNS_PORT=5353
CHECK_INTERVAL=1
GRACE_SECONDS=0
ALLOW_SECONDS=30
DRY_RUN=1
EOF
: > "$NFT_LOG"
/bin/sh "$BASE/leakguard" check
/bin/sh "$BASE/leakguard" check
python3 - "$LEAKGUARD_STATE_DIR/status.json" <<'PYJSON'
import json, sys
s=json.load(open(sys.argv[1]))
assert s['dry_run'] is True, s
assert s['blocked'] is False, s
assert s['leak_state'] == 'LEAK', s
print('ok: dry-run is non-blocking')
PYJSON
if grep -q 'add table inet leakguard' "$NFT_LOG"; then
  echo 'FAIL: dry-run called nft add table' >&2
  exit 1
fi
echo 'ok: dry-run left nft untouched'
