#!/bin/sh
# R1/R2 Mutation Self-Verification for leakguard-openwrt (isolated copies only).
# Each mutant breaks a real security or state-machine invariant and asserts exact failure detection.
set -eu
BASE=$(cd "$(dirname "$0")" && pwd)

python3 - "$BASE" <<'PY'
import os, shutil, subprocess, sys, tempfile

base = sys.argv[1]

def run_tests(root):
    p = subprocess.run(['/bin/sh', os.path.join(root, 'test_leakguard.sh')],
                       capture_output=True, text=True)
    return p.returncode, p.stdout + "\n" + p.stderr

# 0. Baseline must pass cleanly
rc0, out0 = run_tests(base)
if rc0 != 0:
    print("BASELINE FAILED:\n", out0)
    sys.exit(1)
print("BASELINE PASS: test_leakguard.sh green")

MUTANTS = [
    (
        "M1_BYPASS_CGI_TOKEN",
        "leakguard-control.cgi",
        '[ "$req_token" = "$TOKEN" ] || { printf \'{"ok":false,"error":"bad token","code":"AUTH_FAILED"}\\n\'; exit 0; }',
        'true',
        "FAIL: CGI rejects wrong Bearer token",
    ),
    (
        "M2_AWG_STALE_AS_LEAK",
        "leakguard",
        'state=$([ "$AWG_HS_AGE" -lt 0 -o "$AWG_HS_AGE" -gt 300 ] && echo "AWG_DOWN" || echo "LEAK")',
        'state="LEAK"',
        "FAIL: AWG >300s stale handshake reports AWG_DOWN without blocking",
    ),
    (
        "M3_SKIP_AUTO_BLOCK_GUARD",
        "leakguard",
        'elif [ "$DRY_RUN" = "1" ] || [ "$AUTO_BLOCK" = "0" ]; then',
        'elif [ "$DRY_RUN" = "1" ]; then',
        "FAIL: AUTO_BLOCK=0 reports LEAK without blocking",
    ),
    (
        "M4_REINTRODUCE_WILDCARD_CORS",
        "leakguard-control.cgi",
        "echo 'Cache-Control: no-store'\necho",
        "echo 'Access-Control-Allow-Origin: *'\necho 'Cache-Control: private, no-store'\necho",
        "FAIL: CGI omits wildcard CORS header",
    ),
    (
        "M5_BREAK_NSLOOKUP_FALLBACK",
        "leakguard",
        '    elif command -v nslookup >/dev/null 2>&1; then\n      resolver=$(nslookup -type=txt -port="$DNS_PORT" o-o.myaddr.l.google.com 127.0.0.1 2>/dev/null \\\n        | awk -F\'"\' \'/text =/{for(i=2;i<=NF;i+=2) if($i !~ /^edns/ && $i ~ /([0-9]+\\.){3}[0-9]+|:/) {print $i; exit}}\')',
        '    elif false; then\n      resolver=""',
        "FAIL: nslookup TXT fallback resolves DNS IP without dig",
    ),
    (
        "M6_DROP_YAML_CLASH_SECRET",
        "leakguard",
        '  if [ -z "$tok" ]; then\n    cfg=$(uci -q get openclash.config.config_path 2>/dev/null || true)',
        '  if false; then\n    cfg=""',
        "FAIL: clash_api_token falls back to YAML secret",
    ),
]

all_ok = True
for mid, fname, anchor, repl, expect_sig in MUTANTS:
    iso = tempfile.mkdtemp(prefix='lg-mut-')
    try:
        shutil.copytree(base, os.path.join(iso, 'repo'), ignore=shutil.ignore_patterns('.git'))
        tfile = os.path.join(iso, 'repo', fname)
        src = open(tfile).read()
        assert src.count(anchor) == 1, f"{mid}: anchor count != 1 ({src.count(anchor)})"
        mut = src.replace(anchor, repl, 1)
        assert mut != src and anchor not in mut, f"{mid}: mutation did not apply!"
        open(tfile, 'w').write(mut)
        rc, out = run_tests(os.path.join(iso, 'repo'))
        hit = (rc != 0 and expect_sig in out)
        if not hit:
            all_ok = False
        actual = [l.strip() for l in out.splitlines() if l.strip().startswith('FAIL:')]
        print(f"  {'MUTANT-RED-OK' if hit else 'MUTANT-MISMATCH'} {mid} expected={[expect_sig]} actual={actual}")
    finally:
        shutil.rmtree(iso, ignore_errors=True)

if not all_ok:
    sys.exit(1)
print("ALL LEAKGUARD-OPENWRT R1/R2 MUTATIONS PASSED")
PY
