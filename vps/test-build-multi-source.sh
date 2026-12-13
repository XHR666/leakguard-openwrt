#!/bin/sh
# Fail-closed checks for build-multi-source.py. Uses only documentation IPs.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

cat > airport.yaml <<'YAML'
proxies:
  - {name: Airport-A, type: ss, server: 203.0.113.1, port: 443, cipher: aes-128-gcm, password: x}
  - {name: Airport-B, type: ss, server: 203.0.113.2, port: 443, cipher: aes-128-gcm, password: x}
secret: test-secret
YAML
cat > vps1.yaml <<'YAML'
proxies:
  - {name: VPS1-Hy2, type: hysteria2, server: 203.0.113.10, port: 8443, password: x, sni: www.bing.com, skip-cert-verify: true}
  - {name: VPS1-Reality, type: vless, server: 203.0.113.10, port: 443, uuid: 00000000-0000-0000-0000-000000000000, tls: true}
YAML
cat > vps2.yaml <<'YAML'
proxies:
  - {name: VPS2-Hy2, type: hysteria2, server: 203.0.113.20, port: 8443, password: x, sni: www.bing.com, skip-cert-verify: true}
YAML

check() {
  python3 - "$1" "$2" <<'PY'
import sys, yaml
name, need = sys.argv[1], sys.argv[2]
d = yaml.safe_load(open(name))
groups = [g['name'] for g in d['proxy-groups']]
assert len(groups) == len(set(groups)), groups
last = d['rules'][-1]
assert last.startswith('MATCH,'), last
target = last.split(',', 1)[1]
assert target in groups, (target, groups)
if need == 'ai':
    assert 'AI-VPS-Select' in groups, groups
    assert any(',AI-VPS-Select' in r for r in d['rules']), d['rules']
if need == 'no-ai':
    assert 'AI-VPS-Select' not in groups, groups
PY
}

python3 "$ROOT/build-multi-source.py" --source airport=airport.yaml --output a.yaml
check a.yaml no-ai
python3 "$ROOT/build-multi-source.py" --source vps=vps1.yaml --output v.yaml
check v.yaml no-ai
python3 "$ROOT/build-multi-source.py" --source vps=vps1.yaml --ai-source vps --output va.yaml
check va.yaml ai
python3 "$ROOT/build-multi-source.py" \
  --source airport=airport.yaml --source vps=vps1.yaml \
  --ai-source vps --default-source vps --output both.yaml
check both.yaml ai
python3 "$ROOT/build-multi-source.py" \
  --source a1=airport.yaml --source v1=vps1.yaml --source v2=vps2.yaml \
  --ai-source v1 --default-source v1 --output multi.yaml
check multi.yaml ai
# A source with no proxies must fail, not emit a half config.
cat > empty.yaml <<'YAML'
proxies: []
YAML
if python3 "$ROOT/build-multi-source.py" --source empty=empty.yaml --output empty-out.yaml >/dev/null 2>&1; then
  echo "expected empty source to fail" >&2
  exit 1
fi
echo "multi-source checks: PASS"
