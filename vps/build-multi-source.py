#!/usr/bin/env python3
"""Build a switchable Mihomo/OpenClash config from multiple proxy sources.

Sources are plaintext Clash/Mihomo YAML files (airport exports or the
clash-nodes.yaml produced by install-singbox.sh).  The generated file contains
credentials from the sources; keep it 0600 and never commit it.

Examples:
  # only airport
  build-multi-source.py --source airport=airport.yaml --output out.yaml

  # only VPS
  build-multi-source.py --source vps=clash-nodes.yaml --output out.yaml

  # airport + VPS, VPS default, AI pinned to VPS
  build-multi-source.py --source airport=airport.yaml --source vps=nodes.yaml \
      --ai-source vps --default-source vps --output out.yaml

  # multiple airports / VPS: repeat --source; repeat names must be unique
  build-multi-source.py --source a1=a1.yaml --source a2=a2.yaml \
      --source v1=v1.yaml --source v2=v2.yaml --default-source v1 \
      --ai-source v1 --output out.yaml

Requires PyYAML.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit("PyYAML is required: python3 -m pip install pyyaml")

DEFAULT_EXCLUDE = r"^(剩余流量|距离下次|套餐到期)$"
AI_DOMAINS = (
    "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
    "openai.org", "sora.com", "chat.com", "claude.ai", "anthropic.com",
    "claudeusercontent.com", "perplexity.ai", "perplexity.com",
)


def load_proxies(path: Path, exclude: re.Pattern[str]) -> list[dict]:
    doc = yaml.safe_load(path.read_text(encoding="utf-8"))
    if not isinstance(doc, dict) or not isinstance(doc.get("proxies"), list):
        raise ValueError(f"{path}: expected a top-level proxies list")
    out = []
    for node in doc["proxies"]:
        if not isinstance(node, dict) or not node.get("name"):
            continue
        if exclude.search(str(node["name"])):
            continue
        out.append(node)
    if not out:
        raise ValueError(f"{path}: no usable proxies")
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", action="append", default=[],
                    metavar="NAME=PATH", help="one or more NAME=YAML sources")
    ap.add_argument("--output", required=True, type=Path)
    ap.add_argument("--ai-source", default=None,
                    help="source NAME whose nodes form the fixed AI group")
    ap.add_argument("--default-source", default=None,
                    help="source NAME selected first in Main-Select")
    ap.add_argument("--secret", default="",
                    help="controller secret; also read from the first source if omitted")
    ap.add_argument("--exclude-name-regex", default=DEFAULT_EXCLUDE)
    args = ap.parse_args()
    if not args.source:
        sys.exit("at least one --source is required")

    exclude = re.compile(args.exclude_name_regex)
    sources: dict[str, list[dict]] = {}
    first_doc: dict = {}
    for spec in args.source:
        if "=" not in spec:
            sys.exit(f"bad --source {spec!r}; use NAME=PATH")
        name, raw = spec.split("=", 1)
        if not name or name in sources:
            sys.exit(f"empty or duplicate source name: {name!r}")
        path = Path(raw)
        sources[name] = load_proxies(path, exclude)
        doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        if not first_doc:
            first_doc = doc

    if args.default_source and args.default_source not in sources:
        sys.exit(f"unknown --default-source {args.default_source!r}")
    if args.ai_source and args.ai_source not in sources:
        sys.exit(f"unknown --ai-source {args.ai_source!r}")
    default = args.default_source or next(iter(sources))

    all_proxies: list[dict] = []
    seen: set[str] = set()
    for nodes in sources.values():
        for node in nodes:
            if node["name"] not in seen:
                all_proxies.append(node)
                seen.add(node["name"])

    multiple = len(sources) > 1
    groups = []
    for name, nodes in sources.items():
        groups.append({
            "name": f"{name}-Select", "type": "select",
            "proxies": [n["name"] for n in nodes],
        })
    source_groups = [f"{name}-Select" for name in sources]
    if multiple:
        main_group = {"name": "Main-Select", "type": "select",
                      "proxies": [f"{default}-Select"] +
                                 [g for g in source_groups if g != f"{default}-Select"]}
    else:
        main_group = groups[0]
    if args.ai_source:
        ai_group = {"name": "AI-VPS-Select", "type": "select",
                    "proxies": [n["name"] for n in sources[args.ai_source]]}
        groups.append(ai_group)

    local_rules = [
        "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
        "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
        "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
        "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
        "IP-CIDR,169.254.0.0/16,DIRECT,no-resolve",
        "DOMAIN-SUFFIX,lan,DIRECT",
        "DOMAIN-SUFFIX,local,DIRECT",
    ]
    rules = []
    if args.ai_source:
        rules += [f"DOMAIN-SUFFIX,{d},AI-VPS-Select" for d in AI_DOMAINS]
    rules += local_rules + (["MATCH,Main-Select"] if multiple else
                            [f"MATCH,{default}-Select"])

    secret = args.secret or str(first_doc.get("secret") or "")
    cfg = {
        "mixed-port": 7890, "allow-lan": True, "bind-address": "*",
        "mode": "rule", "log-level": "warning",
        "external-controller": "127.0.0.1:9090", "secret": secret,
        "unified-delay": True, "tcp-concurrent": True,
        "profile": {"store-selected": True, "store-fake-ip": False},
        "dns": {
            "enable": True, "listen": "0.0.0.0:7874", "ipv6": False,
            "enhanced-mode": "fake-ip", "fake-ip-range": "198.18.0.1/16",
            "fake-ip-filter": ["*.lan", "*.local", "*.localdomain", "localhost"],
            "default-nameserver": ["223.5.5.5", "119.29.29.29"],
            "nameserver": ["https://1.1.1.1/dns-query", "https://dns.google/dns-query"],
            "proxy-server-nameserver": ["223.5.5.5", "119.29.29.29"],
            "respect-rules": True,
        },
        "proxies": all_proxies,
        "proxy-groups": groups + ([main_group] if multiple else []),
        "rules": rules,
    }
    args.output.write_text(
        yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False, width=120),
        encoding="utf-8",
    )
    args.output.chmod(0o600)
    print(f"sources={list(sources)} default={default} "
          f"ai={args.ai_source or '-'} nodes={len(all_proxies)}")
    all_groups = groups + ([main_group] if multiple else [])
    print(f"groups={[g['name'] for g in all_groups]} output={args.output} (0600)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
