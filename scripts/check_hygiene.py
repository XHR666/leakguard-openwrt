#!/usr/bin/env python3
"""
Repository security, R14 release-hygiene, and shell-syntax gate for leakguard-openwrt.
Generic patterns only (no personal literals embedded in this script).
"""
import ipaddress
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SKIP_EXT = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".ico", ".tar", ".gz", ".zip"}

ALLOWED_PUBLIC_IPS = {
    "1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9",
    "223.5.5.5", "223.6.6.6", "114.114.114.114", "119.29.29.29",
}
TEST_FIXTURE_IPS = {"1.2.3.4", "5.6.7.8"}

IPV4_RE = re.compile(r"(?<![0-9.])((?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3})(?![0-9.])")
IPV6_RE = re.compile(r"(?<![0-9A-Fa-f:])([0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{0,4}){2,7})(?![0-9A-Fa-f:])")
MAC_RE = re.compile(r"(?<![0-9A-Fa-f:])((?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2})(?![0-9A-Fa-f:])")

ALLOWED_PUBLIC_IPV6 = {
    "2001:4860:4860::8888", "2001:4860:4860::8844",
    "2606:4700:4700::1111", "2606:4700:4700::1001",
}

SECRET_PATTERNS = [
    ("PEM private key", re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----")),
    ("GitHub token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b|github_pat_[A-Za-z0-9_]{20,}")),
    ("Cloud/API key", re.compile(r"\bAIzaSy[A-Za-z0-9_-]{20,}\b|\bsk-[A-Za-z0-9]{24,}\b")),
    ("Real AGE secret key", re.compile(r"AGE-SECRET-KEY-1[A-Z0-9]{40,}")),
    ("WireGuard/AWG 44-char PrivateKey", re.compile(r"(?:PrivateKey|private-key)\s*[:=]\s*['\"]?[A-Za-z0-9+/]{42,43}=['\"]?")),
    ("Personal tunnel subnet 10.9.9.x", re.compile(r"(?<![0-9.])10\.9\.9\.\d{1,3}(?![0-9.])")),
    ("Personal email or config leak", re.compile(r"\b[0-9]{5,}@qq\.com\b|\bnmb(?:\.merged)?\.yaml\b|\bNMB_(?:FILE|DEFAULT)\b", re.IGNORECASE)),
    ("Local workstation path", re.compile("/" + "root/" + "Desktop|" + "/" + "home/[a-zA-Z0-9_-]+/|/Users/[a-zA-Z0-9_-]+/|C:\\\\Users\\\\")),
    ("R14 user-quote or draft meta", re.compile(
        "\u7528\u6237\u8bf4|\u7528\u6237\u5b9e\u6d4b|\u7528\u6237\u8981\u6c42|\u7528\u6237\u53cd\u9988|"
        "\u7528\u6237\u539f\u8bdd|\u7528\u6237\u660e\u786e|\u53d1\u5e03\u524d\u9700|\u5f85\u6279\u51c6|\u5185\u90e8\u8bf4\u660e"
    )),
]

def is_allowed_ipv6(ip_str: str) -> bool:
    if "::" not in ip_str and ip_str.count(":") < 3:
        return True
    try:
        ip = ipaddress.IPv6Address(ip_str)
    except ValueError:
        return True
    if str(ip) in ALLOWED_PUBLIC_IPV6:
        return True
    if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified or ip.is_reserved:
        return True
    if ip in ipaddress.IPv6Network("2001:db8::/32"):
        return True
    return False

def is_allowed_mac(mac_str: str) -> bool:
    low = mac_str.lower()
    return low in ("00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff") or low.startswith("00:00:5e:00:53:")

def is_allowed_ipv4(ip_str: str, relpath: str) -> bool:
    if ip_str in ALLOWED_PUBLIC_IPS:
        return True
    if "test" in relpath.lower() and ip_str in TEST_FIXTURE_IPS:
        return True
    try:
        ip = ipaddress.IPv4Address(ip_str)
    except ValueError:
        return True
    if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified or ip.is_reserved:
        return True
    for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "100.64.0.0/10", "198.18.0.0/15"):
        if ip in ipaddress.IPv4Network(net):
            return True
    if ip_str.startswith("255."):
        return True
    return False

def main():
    files = subprocess.check_output(
        ["git", "-C", REPO, "ls-files", "--cached", "--others", "--exclude-standard"],
        text=True,
    ).splitlines()
    violations = []
    sh_checked = 0
    for rel in files:
        if rel == "scripts/check_hygiene.py":
            continue
        full = os.path.join(REPO, rel)
        if not os.path.isfile(full):
            continue
        _, ext = os.path.splitext(rel.lower())
        if ext in SKIP_EXT:
            continue
        text = open(full, errors="ignore").read()

        for label, pat in SECRET_PATTERNS:
            for m in pat.finditer(text):
                ln = text[:m.start()].count("\n") + 1
                violations.append((rel, ln, label, m.group(0)))

        for m in IPV4_RE.finditer(text):
            ip_s = m.group(1)
            if not is_allowed_ipv4(ip_s, rel):
                ln = text[:m.start()].count("\n") + 1
                violations.append((rel, ln, "Unexpected public IPv4", ip_s))

        for m in IPV6_RE.finditer(text):
            ip6 = m.group(1)
            if not is_allowed_ipv6(ip6):
                ln = text[:m.start()].count("\n") + 1
                violations.append((rel, ln, "Unexpected global IPv6", ip6))

        for m in MAC_RE.finditer(text):
            mac = m.group(1)
            if not is_allowed_mac(mac):
                ln = text[:m.start()].count("\n") + 1
                violations.append((rel, ln, "Unexpected hardware MAC", mac))

        first = text.splitlines()[0] if text else ""
        if first.startswith("#!/bin/sh") or first.startswith("#!/usr/bin/env sh") or rel.endswith(".sh"):
            r = subprocess.run(["sh", "-n", full], capture_output=True, text=True)
            sh_checked += 1
            if r.returncode != 0:
                violations.append((rel, 1, "Shell syntax error", r.stderr.strip()))

    print(f"[hygiene] Scanned {len(files)} files, syntax-checked {sh_checked} scripts, violations={len(violations)}")
    for v in violations:
        print(f"  FAIL: {v[0]}:{v[1]} ({v[2]}): {v[3]}")
    sys.exit(0 if not violations else 1)

if __name__ == "__main__":
    main()
