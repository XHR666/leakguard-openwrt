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
export OC_JSON_DIR="$TMP/oc"
export LEAKGUARD_VPS_NODES_FILE="$TMP/oc/vps-nodes.yaml"
export LEAKGUARD_DIRECT_FLAG="$TMP/oc-direct.active"
mkdir -p "$OC_JSON_DIR"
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
  *http://127.0.0.1:*/proxies*)
    if [ -n "${CURL_AUTH_LOG:-}" ]; then
      printf '%s\n' "$*" >> "$CURL_AUTH_LOG"
    fi
    if [ -n "${OC_REQUIRE_TOKEN:-}" ]; then
      case "$*" in
        *"Bearer $OC_REQUIRE_TOKEN"*) ;;
        *) printf '{"message":"Unauthorized"}\n'; exit 0 ;;
      esac
    fi
    case "${OC_API_MODE:-fail}" in
      vps) cat "$OC_JSON_DIR/vps.json" ;;
      vpsfile) cat "$OC_JSON_DIR/vpsfile.json" ;;
      vpsprovider) cat "$OC_JSON_DIR/vpsprovider.json" ;;
      airport) cat "$OC_JSON_DIR/airport.json" ;;
      directnode) cat "$OC_JSON_DIR/directnode.json" ;;
      unauth) printf '{"message":"Unauthorized"}\n' ;;
      fail) exit 7 ;;
      *) printf '' ;;
    esac ;;
  *cdn-cgi/trace*) printf 'ip=1.2.3.4\nloc=SG\n' ;;
  *ip-api.com/json/*)
    if [ "${CURL_MODE:-mismatch}" = "match" ]; then echo '{"countryCode":"SG"}'; else echo '{"countryCode":"TW"}'; fi ;;
  *edns.ip-api.com/json*)
    if [ "${OC_SKIP_EDNS:-0}" = "1" ]; then
      echo '{}'
    elif [ "${CURL_MODE:-mismatch}" = "match" ]; then echo '{"dns":{"ip":"5.6.7.8","geo":"Singapore"}}'; else echo '{"dns":{"ip":"5.6.7.8","geo":"Taiwan"}}'; fi ;;
  *api.ipify.org*) echo 1.2.3.4 ;;
  *) echo "" ;;
esac
EOF
cat > "$BIN/dig" <<'EOF'
#!/bin/sh
echo 5.6.7.8
EOF
cat > "$BIN/jsonfilter" <<'EOF'
#!/usr/bin/env python3
import json, sys

def parse_path(expr):
    if not expr.startswith('@'):
        raise ValueError('bad expression')
    i, n, parts = 1, len(expr), []
    while i < n:
        c = expr[i]
        if c == '.':
            i += 1
            start = i
            while i < n and expr[i] not in '.[':
                i += 1
            if i == start:
                raise ValueError('empty key')
            parts.append(expr[start:i])
        elif c == '[':
            i += 1
            if i < n and expr[i] in '"\'':
                quote = expr[i]
                i += 1
                buf = []
                while i < n:
                    ch = expr[i]
                    if ch == '\\' and i + 1 < n:
                        buf.append(expr[i + 1]); i += 2; continue
                    if ch == quote:
                        i += 1
                        break
                    buf.append(ch); i += 1
                if i >= n or expr[i] != ']':
                    raise ValueError('missing ]')
                i += 1
                parts.append(''.join(buf))
            else:
                start = i
                while i < n and expr[i] != ']':
                    i += 1
                if i >= n:
                    raise ValueError('missing ]')
                parts.append(int(expr[start:i]))
                i += 1
        else:
            raise ValueError('bad syntax')
    return parts

def main():
    args = sys.argv[1:]
    expr = infile = None
    i = 0
    while i < len(args):
        if args[i] == '-i':
            i += 1
            infile = args[i]
        elif args[i] == '-e':
            i += 1
            expr = args[i]
        i += 1
    if not expr:
        sys.exit(1)
    try:
        if infile:
            with open(infile, encoding='utf-8') as f:
                data = json.load(f)
        else:
            data = json.load(sys.stdin)
        for part in parse_path(expr):
            data = data[part]
    except Exception:
        sys.exit(1)
    if data is None:
        sys.exit(1)
    if isinstance(data, bool):
        print('true' if data else 'false')
    elif isinstance(data, (dict, list)):
        print(json.dumps(data, ensure_ascii=False, separators=(',', ':')))
    else:
        print(data)

main()
EOF
cat > "$BIN/nft" <<'EOF'
#!/bin/sh
echo "$*" >> "$NFT_LOG"
exit 0
EOF
cat > "$BIN/uci" <<'EOF'
#!/bin/sh
key=$3
case "$key" in
  openclash.config.proxy_mode) printf '%s\n' "${OC_PROXY_MODE:-rule}" ;;
  openclash.config.cn_port) printf '%s\n' "${OC_CN_PORT:-9090}" ;;
  openclash.config.dashboard_password)
    if [ "${OC_EMPTY_DASH_PW:-0}" = "1" ]; then
      exit 1
    fi
    printf '%s\n' "${OC_DASHBOARD_PASSWORD:-offline-test-secret}" ;;
  openclash.config.config_path)
    if [ -n "${OC_CONFIG_PATH:-}" ]; then
      printf '%s\n' "$OC_CONFIG_PATH"
    else
      exit 1
    fi ;;
  *) exit 1 ;;
esac
EOF
chmod 0755 "$BIN/curl" "$BIN/dig" "$BIN/jsonfilter" "$BIN/nft" "$BIN/uci"

cat > "$OC_JSON_DIR/vps.json" <<'EOF'
{"proxies":{"Main-Select":{"type":"Selector","now":"VPS-Select","all":["VPS-Select","Airport-Select"]},"VPS-Select":{"type":"Selector","now":"VPS-Hy2","all":["VPS-Hy2","VPS-Reality"]},"VPS-Hy2":{"type":"Hysteria2"},"VPS-Reality":{"type":"Vless"},"Airport-Select":{"type":"Selector","now":"Airport-HK","all":["Airport-HK"]},"Airport-HK":{"type":"Vmess"},"DIRECT":{"type":"Direct"}}}
EOF
cat > "$OC_JSON_DIR/airport.json" <<'EOF'
{"proxies":{"Main-Select":{"type":"Selector","now":"Airport-Select","all":["VPS-Select","Airport-Select"]},"VPS-Select":{"type":"Selector","now":"VPS-Hy2","all":["VPS-Hy2"]},"VPS-Hy2":{"type":"Hysteria2"},"Airport-Select":{"type":"Selector","now":"Airport-JP","all":["Airport-JP","Airport-HK"]},"Airport-JP":{"type":"Vmess"}}}
EOF
cat > "$OC_JSON_DIR/vpsfile.json" <<'EOF'
{"proxies":{"Main-Select":{"type":"Selector","now":"Custom-Select","all":["Custom-Select"]},"Custom-Select":{"type":"Selector","now":"Edge-Hy2","all":["Edge-Hy2"]},"Edge-Hy2":{"type":"Hysteria2"}}}
EOF
cat > "$OC_JSON_DIR/vpsprovider.json" <<'EOF'
{"proxies":{"Main-Select":{"type":"Selector","now":"VPS-Select","all":["VPS-Select"]},"VPS-Select":{"type":"Selector","now":"VPS-Hy2","all":["VPS-Hy2"]}}}
EOF
cat > "$OC_JSON_DIR/directnode.json" <<'EOF'
{"proxies":{"Main-Select":{"type":"Selector","now":"DIRECT","all":["DIRECT"]},"DIRECT":{"type":"Direct"}}}
EOF
cat > "$LEAKGUARD_VPS_NODES_FILE" <<'EOF'
proxies:
  - name: "Edge-Hy2"
    type: hysteria2
EOF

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

# Proxy source resolution through the OpenClash/Mihomo external controller API.
python3 - "$BASE/leakguard" <<'PY'
import json, os, subprocess, sys, tempfile

script = sys.argv[1]

def run(api_mode, proxy_mode='rule', status_only=False):
    env = os.environ.copy()
    env['OC_API_MODE'] = api_mode
    env['OC_PROXY_MODE'] = proxy_mode
    env['CURL_MODE'] = 'match'
    state = tempfile.mkdtemp(prefix='lg-proxy-')
    env['LEAKGUARD_STATE_DIR'] = state
    env['LEAKGUARD_DIRECT_FLAG'] = os.path.join(state, 'direct.active')
    if status_only:
        r = subprocess.run(['/bin/sh', script, 'status'], env=env, check=True,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        return json.loads(r.stdout)
    subprocess.run(['/bin/sh', script, 'check'], env=env, check=True,
                   stdout=subprocess.DEVNULL)
    with open(os.path.join(state, 'status.json')) as f:
        return json.load(f)

def expect(cond, msg):
    if not cond:
        raise SystemExit('FAIL: ' + msg)
    print('ok:', msg)

s = run('vps')
expect(s['proxy_source'] == 'self_vps', 'VPS chain classified as self_vps')
expect(s['proxy_source_label'] == '自建 VPS', 'VPS label is 自建 VPS')
expect(s['proxy_chain'] == 'Main-Select → VPS-Select → VPS-Hy2',
       'VPS chain contains selectors and final node')
expect(s['proxy_node'] == 'VPS-Hy2' and s['proxy_type'] == 'hysteria2',
       'VPS final node/type')
expect(s['egress_ip'] == '1.2.3.4' and s['proxy_mode'] == 'rule',
       'existing egress fields still populated')

s = run('airport')
expect(s['proxy_source'] == 'airport', 'airport chain classified as airport')
expect(s['proxy_source_label'] == '机场', 'airport label is 机场')
expect(s['proxy_chain'] == 'Main-Select → Airport-Select → Airport-JP',
       'airport chain contains selectors and final node')
expect(s['proxy_node'] == 'Airport-JP' and s['proxy_type'] == 'vmess',
       'airport final node/type')

s = run('vpsfile')
expect(s['proxy_source'] == 'self_vps',
       'node listed in vps-nodes.yaml classified as self_vps')
expect(s['proxy_node'] == 'Edge-Hy2', 'vps-nodes.yaml match uses final node name')

s = run('vpsprovider')
expect(s['proxy_source'] == 'self_vps',
       'provider-backed VPS node still classified self_vps')
expect(s['proxy_chain'] == 'Main-Select → VPS-Select → VPS-Hy2',
       'provider chain preserved when node type is absent')
expect(s['proxy_node'] == 'VPS-Hy2' and s['proxy_type'] == '',
       'provider final node kept with empty optional type')

s = run('fail')
expect(s['proxy_source'] == 'unknown' and s['proxy_source_label'] == '未知',
       'API failure yields unknown/未知')
expect(s['proxy_chain'] == '' and s['proxy_node'] == '' and s['proxy_type'] == '',
       'API failure leaves proxy details empty')
expect(s['egress_ip'] == '1.2.3.4' and s['leak_state'] == 'OK',
       'status still written after API failure')

s = run('unauth')
expect(s['proxy_source'] == 'unknown', 'API auth failure yields unknown')

s = run('vps', proxy_mode='direct')
expect(s['proxy_source'] == 'direct' and s['proxy_source_label'] == '直连',
       'DIRECT mode reports direct/直连')
expect(s['leak_state'] == 'DIRECT', 'DIRECT mode state preserved')

s = run('directnode')
expect(s['proxy_source'] == 'direct' and s['proxy_source_label'] == '直连',
       'API direct selection reports direct/直连')

s = run('fail', status_only=True)
expect(s['proxy_source'] == 'unknown' and s['proxy_source_label'] == '未知',
       'status default JSON includes proxy fields')
for k in ('proxy_chain', 'proxy_node', 'proxy_type'):
    expect(k in s and s[k] == '', 'status default JSON includes ' + k)

print('ALL LEAKGUARD PROXY SOURCE TESTS PASSED')
PY

# v1.2.0 checks: Kernel AWG awareness, AWG_DOWN (>300s stale handshake), AUTO_BLOCK=0 read-only alerting,
# and leakguard-control.cgi Authorization: Bearer auth + zero wildcard CORS header.
cat > "$BIN/awg" <<'EOF'
#!/bin/sh
now=$(date +%s)
case "$*" in
  *latest-handshakes*)
    if [ "${MOCK_HS_OFFSET:-10}" = "missing" ]; then
      echo "peer1 0"
    else
      echo "peer1 $((now - ${MOCK_HS_OFFSET:-10}))"
    fi ;;
  *endpoints*) echo "peer1 203.0.113.10:51820" ;;
esac
EOF
chmod 0755 "$BIN/awg"

python3 - "$BASE" "$TMP" <<'PY'
import json, os, subprocess, sys

base, tmp = sys.argv[1], sys.argv[2]
lg = os.path.join(base, 'leakguard')
cgi = os.path.join(base, 'leakguard-control.cgi')
nft_log = os.environ['NFT_LOG']

def expect(cond, msg):
    if not cond:
        raise SystemExit('FAIL: ' + msg)
    print('ok:', msg)

# 1. AUTO_BLOCK=0 read-only alerting (never writes nft)
conf_ro = os.path.join(tmp, 'ro.conf')
st_ro = os.path.join(tmp, 'st-ro')
open(conf_ro, 'w').write("WAN_IF=eth0\nLAN_IF=br-lan\nDNS_PORT=5353\nCHECK_INTERVAL=10\nGRACE_SECONDS=0\nALLOW_SECONDS=30\nDRY_RUN=0\nAUTO_BLOCK=0\n")
open(nft_log, 'w').close()
env_ro = dict(os.environ, LEAKGUARD_CONF=conf_ro, LEAKGUARD_STATE_DIR=st_ro, CURL_MODE='mismatch', LEAKGUARD_MOCK_AWG='0')
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_ro)
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_ro)
s_ro = json.load(open(os.path.join(st_ro, 'status.json')))
expect(s_ro['leak_state'] == 'LEAK' and s_ro['blocked'] is False and s_ro['auto_block'] is False, 'AUTO_BLOCK=0 reports LEAK without blocking')
expect('add table inet leakguard' not in open(nft_log).read(), 'AUTO_BLOCK=0 leaves nft untouched')

# 2. Kernel AWG healthy + stale (>300s) -> AWG_DOWN without auto-blocking
st_awg = os.path.join(tmp, 'st-awg')
open(nft_log, 'w').close()
env_awg = dict(os.environ, LEAKGUARD_STATE_DIR=st_awg, CURL_MODE='match', LEAKGUARD_MOCK_AWG='1', MOCK_HS_OFFSET='15')
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_awg)
s_awg = json.load(open(os.path.join(st_awg, 'status.json')))
expect(s_awg['proxy_source'] == 'kernel_awg' and s_awg['leak_state'] == 'OK' and s_awg['awg_handshake_age'] >= 0, 'AWG healthy check reports kernel_awg OK')

env_awg_stale = dict(env_awg, MOCK_HS_OFFSET='65000', CURL_MODE='mismatch')
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_awg_stale)
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_awg_stale)
s_stale = json.load(open(os.path.join(st_awg, 'status.json')))
expect(s_stale['leak_state'] == 'AWG_DOWN' and s_stale['blocked'] is False and s_stale['awg_handshake_age'] > 300, 'AWG >300s stale handshake reports AWG_DOWN without blocking')
expect('add table inet leakguard' not in open(nft_log).read(), 'AWG stale handshake leaves nft untouched')

# 3. CGI Authorization: Bearer auth, bad token rejection, and zero wildcard CORS header
tok_file = os.path.join(tmp, 'tok')
open(tok_file, 'w').write('TEST_BEARER_SECRET_42\n')
def call_cgi(qs, extra=None):
    e = dict(os.environ, QUERY_STRING=qs, LEAKGUARD_TOKEN_FILE=tok_file, LEAKGUARD_STATUS_FILE=os.path.join(st_awg, 'status.json'), LEAKGUARD_BIN=lg)
    if extra: e.update(extra)
    out = subprocess.check_output(['/bin/sh', cgi], env=e, text=True)
    hdr, _, body = out.partition('\n\n')
    return hdr, json.loads(body.strip())

hdr_bad, res_bad = call_cgi('action=status', {'HTTP_AUTHORIZATION': 'Bearer WRONG'})
expect(res_bad.get('ok') is False and res_bad.get('code') == 'AUTH_FAILED', 'CGI rejects wrong Bearer token')
expect('Access-Control-Allow-Origin: *' not in hdr_bad, 'CGI omits wildcard CORS header')

hdr_ok, res_ok = call_cgi('action=status', {'HTTP_AUTHORIZATION': 'Bearer TEST_BEARER_SECRET_42'})
expect(res_ok.get('ok') is True and res_ok.get('leak_state') == 'AWG_DOWN', 'CGI accepts Authorization: Bearer header')

# 4. v1.2.1: BusyBox nslookup TXT fallback when dig is absent
nodig_bin = os.path.join(tmp, 'nodig-bin')
os.makedirs(nodig_bin, exist_ok=True)
import shutil as _sh
for cmd in ('sh', 'awk', 'sed', 'tr', 'head', 'cat', 'mkdir', 'rm', 'mv', 'date', 'grep', 'mktemp', 'wc', 'ls', 'env', 'python3'):
    p = _sh.which(cmd)
    if p and not os.path.exists(os.path.join(nodig_bin, cmd)):
        os.symlink(p, os.path.join(nodig_bin, cmd))
for mcmd in ('curl', 'jsonfilter', 'nft', 'uci', 'awg'):
    os.symlink(os.path.join(tmp, 'bin', mcmd), os.path.join(nodig_bin, mcmd))
nsl_path = os.path.join(nodig_bin, 'nslookup')
open(nsl_path, 'w').write(
    '#!/bin/sh\n'
    'echo "Server: 127.0.0.1"\n'
    'echo \'o-o.myaddr.l.google.com\ttext = "edns0-client-subnet 198.51.100.0/24"\'\n'
    'echo \'o-o.myaddr.l.google.com\ttext = "5.6.7.8"\'\n'
)
os.chmod(nsl_path, 0o755)
st_nsl = os.path.join(tmp, 'st-nsl')
env_nsl = dict(os.environ, PATH=nodig_bin, LEAKGUARD_STATE_DIR=st_nsl, CURL_MODE='match', OC_SKIP_EDNS='1', LEAKGUARD_MOCK_AWG='0')
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_nsl)
s_nsl = json.load(open(os.path.join(st_nsl, 'status.json')))
expect(s_nsl['dns_ip'] == '5.6.7.8' and s_nsl['dns_geo'] == 'SG' and s_nsl['leak_state'] == 'OK', 'nslookup TXT fallback resolves DNS IP without dig')

# 5. v1.2.1: clash_api_token reads OpenClash YAML secret when dashboard_password is empty
cfg_yaml = os.path.join(tmp, 'oc-cfg.yaml')
open(cfg_yaml, 'w').write('mode: rule\nsecret: "YAML_CLASH_SEC_88"\n')
auth_log = os.path.join(tmp, 'curl-auth.log')
st_yaml = os.path.join(tmp, 'st-yaml')
env_yaml = dict(
    os.environ,
    LEAKGUARD_STATE_DIR=st_yaml,
    CURL_MODE='match',
    LEAKGUARD_MOCK_AWG='0',
    OC_API_MODE='vps',
    OC_EMPTY_DASH_PW='1',
    OC_CONFIG_PATH=cfg_yaml,
    OC_REQUIRE_TOKEN='YAML_CLASH_SEC_88',
    CURL_AUTH_LOG=auth_log,
)
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_yaml)
s_yaml = json.load(open(os.path.join(st_yaml, 'status.json')))
auth_txt = open(auth_log).read() if os.path.exists(auth_log) else ''
expect(s_yaml['proxy_source'] == 'self_vps' and 'Bearer YAML_CLASH_SEC_88' in auth_txt, 'clash_api_token falls back to YAML secret')

# 6. v1.2.1: awg_is_active uses pidof (detects AWG when clash not running, defers when clash_meta running)
pid_bin = os.path.join(tmp, 'pid-bin')
os.makedirs(pid_bin, exist_ok=True)
open(os.path.join(pid_bin, 'ip'), 'w').write('#!/bin/sh\nexit 0\n')
open(os.path.join(pid_bin, 'pidof'), 'w').write('#!/bin/sh\n[ "${MOCK_CLASH_RUNNING:-0}" = "1" ] && [ "$1" = "clash_meta" ] && { echo 1234; exit 0; }\nexit 1\n')
os.chmod(os.path.join(pid_bin, 'ip'), 0o755)
os.chmod(os.path.join(pid_bin, 'pidof'), 0o755)
st_pid1 = os.path.join(tmp, 'st-pid1')
env_pid1 = dict(os.environ, PATH=pid_bin + ':' + os.environ['PATH'], LEAKGUARD_STATE_DIR=st_pid1, CURL_MODE='match', MOCK_CLASH_RUNNING='0')
env_pid1.pop('LEAKGUARD_MOCK_AWG', None)
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_pid1)
s_pid1 = json.load(open(os.path.join(st_pid1, 'status.json')))
st_pid2 = os.path.join(tmp, 'st-pid2')
env_pid2 = dict(env_pid1, LEAKGUARD_STATE_DIR=st_pid2, MOCK_CLASH_RUNNING='1', OC_API_MODE='vps')
subprocess.run(['/bin/sh', lg, 'check'], check=True, stdout=subprocess.DEVNULL, env=env_pid2)
s_pid2 = json.load(open(os.path.join(st_pid2, 'status.json')))
expect(s_pid1['proxy_source'] == 'kernel_awg' and s_pid2['proxy_source'] == 'self_vps', 'awg_is_active uses pidof to defer when clash_meta runs')

print('ALL LEAKGUARD V1.2 HARDENING & AWG TESTS PASSED')
PY
