# LeakGuard for OpenWrt + OpenClash

Standalone, dependency-light egress/DNS consistency guard for OpenClash.
It intentionally does **not** ship AdGuard Home, the OpenClash Link Android app,
device subscriptions, or any proxy provider credentials.

## What it does

- Periodically compares the observed proxy egress country against the DNS
  resolver path.
- Treats a CN egress as a leak while `REQUIRE_PROXY=1` unless direct mode is
  explicitly active.
- `DRY_RUN=1` by default: computes and logs `LEAK`/`MISMATCH` without touching
  nftables.
- With `DRY_RUN=0`, a mismatch beyond `GRACE_SECONDS` creates a fail-closed
  `inet leakguard` forward drop.
- Device lists:
  - `/etc/leakguard/allow_ips`: exempt devices, never auto-blocked.
  - `/etc/leakguard/block_ips`: always blocked from WAN; takes precedence.
- Explicit `allow`, `block`, `direct` control actions.

## Requirements

- OpenWrt with `nft`, `curl`, `jsonfilter`, `dig`.
- OpenClash installed; LeakGuard reads `openclash.config.proxy_mode` and
  `/tmp/oc-direct.active`.
- WAN/LAN interface names in `/etc/leakguard.conf`.

## Install

```sh
scp -r leakguard-openwrt root@router:/tmp/
ssh root@router sh /tmp/leakguard-openwrt/install.sh
```

The installer only copies files, creates a token/lists, and enables the init
script. It does not start the guard or change nftables.

## Start (after explicit approval)

```sh
uci set openclash.config... # not needed
/etc/init.d/leakguard start
```

Start with `DRY_RUN=1`; inspect `/tmp/leakguard/leakguard.log`. Only after the
router's `whoer`/DNS path is understood should `DRY_RUN=0` be considered.

## Control API

`GET /cgi-bin/leakguard?t=TOKEN&action=status|check|allow|block|lg_get|lg_set`

`lg_set&allow_ips=192.168.1.10,192.168.1.11&block_ips=192.168.1.12`

The token is `/etc/leakguard.token` (0600). The endpoint is LAN-only by uhttpd.

## Safety

- Default is dry-run.
- A global block can cut WAN for every non-exempt LAN device. Keep a local
  console or a physical recovery path.
- Device block rules apply even when no global leak is active.
- The project is independent and MIT licensed; no affiliation with OpenClash,
  Mihomo, AdGuard, or Proxly.
