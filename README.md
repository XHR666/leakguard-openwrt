# LeakGuard for OpenWrt + OpenClash

[English](#english) · [简体中文](#简体中文)

Standalone egress/DNS guard for OpenClash. This repository intentionally
contains **no AdGuard Home, no Android app, no subscription manager, and no
proxy provider credentials**.

---

## English

### What it is

LeakGuard periodically checks whether the observed proxy egress is consistent
with the DNS resolver path. It can enter a fail-closed state and drop LAN →
WAN forwarding when a mismatch persists. It also supports per-device allow and
block lists.

- `DRY_RUN=1` by default: report only; no nftables changes.
- `AUTO_BLOCK=0` (optional read-only mode): alerts (`LEAK` / `AWG_DOWN`) without automatic nftables drops while still allowing explicit manual block/allow.
- `DRY_RUN=0` + `AUTO_BLOCK=1`: mismatches beyond `GRACE_SECONDS` can create an
  `inet leakguard` forward drop.
- Kernel AmneziaWG (`AWG_IF=awgtest`) awareness: detects active Kernel AWG when OpenClash is stopped, reports `proxy_source="kernel_awg"` and `awg_handshake_age`, and alerts `AWG_DOWN` if handshake is missing or stale (`> 300s`) without auto-blocking.
- Device lists:
  - `/etc/leakguard/allow_ips` — never auto-blocked;
  - `/etc/leakguard/block_ips` — always dropped from WAN; takes precedence.
- Control API (supports `Authorization: Bearer <token>`, `X-OC-Token`, or legacy `?t=<token>`): `status`, `check`, `allow`, `block`, `direct`, `lg_get`,
  `lg_set`.

### Important scope and app compatibility

The standalone API is installed at `/cgi-bin/leakguard` and exposes only guard
actions. It is **not** the full `/cgi-bin/oc` endpoint used by the
[OpenClash Link Android app](https://github.com/XHR666/openclash-link-android).
If you want the Android app's full controls, install the router companion from
that repository. Standalone LeakGuard can be used by scripts, curl, or a
custom client.

### Self-hosted VPS (optional)

This repository also carries a generic sing-box VPS deployment under
[`vps/`](vps/README.md) for Hysteria2 + VLESS-Reality. It is independent of the
guard itself and contains no provider credentials.

### Requirements

- OpenWrt with `nft`, `curl`, `jsonfilter`, `uci`, and `dig` (or BusyBox `nslookup` fallback when `bind-dig` is absent).
- OpenClash installed; LeakGuard reads `openclash.config.proxy_mode` and
  `/tmp/oc-direct.active`.
- uhttpd with CGI support; the installer detects the document root
  (`/www` or `/www-control`).
- WAN/LAN interface names in `/etc/leakguard.conf`.
- Root SSH access to the router.

Typical OpenWrt dependency install (package names vary by release):

```sh
opkg update
opkg install curl bind-dig
# nftables/jsonfilter/uhttpd are normally present on OpenWrt 21.02+
```

### Install

From the release tarball:

```sh
scp leakguard-openwrt-1.2.1.tar.gz root@192.168.1.1:/tmp/
ssh root@192.168.1.1 '
  cd /tmp &&
  tar xzf leakguard-openwrt-1.2.1.tar.gz &&
  cd leakguard-openwrt-1.2.1 &&
  sh install.sh
'
```

Or from a git checkout:

```sh
scp -r leakguard-openwrt root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/leakguard-openwrt/install.sh'
```

The installer:

- copies `leakguard` to `/usr/sbin/leakguard`;
- creates `/etc/leakguard.conf`, `/etc/leakguard.token`, and empty allow/block
  lists if missing;
- installs `leakguard-control.cgi` into the detected uhttpd
  `cgi-bin/leakguard`;
- enables the init script;
- **does not start the daemon and does not modify nftables** unless you pass
  `--start`.

To install and start in dry-run immediately:

```sh
sh install.sh --start
```

Read the token (never commit or post it):

```sh
cat /etc/leakguard.token
```

### Configure

Edit `/etc/leakguard.conf`:

```ini
WAN_IF=eth1
LAN_IF=br-lan
DNS_PORT=5353
CHECK_INTERVAL=10
GRACE_SECONDS=30
ALLOW_SECONDS=600
DRY_RUN=1
REQUIRE_PROXY=1
```

- `WAN_IF` / `LAN_IF`: confirm with `ip route` / `ip link`.
- `DNS_PORT`: the resolver port for the DNS egress check.
- `DRY_RUN=1`: always start here.
- `REQUIRE_PROXY=1`: treat a CN egress as a leak while proxy mode is active.

### First run (dry-run)

```sh
/usr/sbin/leakguard check
cat /tmp/leakguard/status.json
tail -n 50 /tmp/leakguard/leakguard.log
nft list tables | grep leakguard || echo "no nft table (expected in dry-run)"
```

The status JSON contains the observed IP/DNS fields, `dry_run`, and the active
proxy path read from the OpenClash/Mihomo external controller
(`127.0.0.1:<openclash.config.cn_port>`, default 9090):

- `proxy_source`: `self_vps`, `airport`, `direct`, or `unknown`;
- `proxy_source_label`: Chinese label (`自建 VPS`, `机场`, `直连`, `未知`);
- `proxy_chain`: selected selector chain, e.g. `Main-Select → VPS-Select → VPS-Hy2`;
- `proxy_node`: final node name;
- `proxy_type`: final node type (e.g. `hysteria2`, `vmess`), empty if unavailable.

`self_vps` is reported when the chain passes a VPS selector, the node name
contains `VPS`, or the final node is listed in `/etc/openclash/vps-nodes.yaml`;
other resolved non-direct proxy nodes are reported as `airport`. The controller
secret is read from `openclash.config.dashboard_password` (fallback: `secret:`
in the active OpenClash YAML config; `/etc/leakguard.token` is never sent to
the Clash API) and the lookup uses a 3-second timeout. If the
controller is unreachable or rejects the request, these fields stay `unknown`
while the rest of the status is still written. The LuCI page displays the
source, chain, node, and type.

### Live fail-closed mode

Only after reviewing dry-run evidence and with an explicit recovery plan:

```sh
sed -i 's/^DRY_RUN=.*/DRY_RUN=0/' /etc/leakguard.conf
/etc/init.d/leakguard start
```

Rollback immediately:

```sh
/etc/init.d/leakguard stop
nft delete table inet leakguard 2>/dev/null || true
```

A global block drops all non-exempt LAN → WAN forwarding. Router SSH and the
control API remain reachable through the router itself.

### Device lists

- `allow_ips`: devices that must never be auto-blocked.
- `block_ips`: devices always blocked from WAN; block wins over allow.

Use the API or edit files (one IP per line):

```sh
curl 'http://192.168.1.1/cgi-bin/leakguard?t=TOKEN&action=lg_get'
curl 'http://192.168.1.1/cgi-bin/leakguard?t=TOKEN&action=lg_set&allow_ips=192.168.1.10&block_ips=192.168.1.20'
```

### LuCI page

On OpenWrt 21.02+ with LuCI JS, the installer adds **Services → LeakGuard**
(status, token, DHCP leases, log, check/allow/block buttons). Open:

`http://<router>/cgi-bin/luci/admin/services/leakguard`

If the menu item does not appear, clear `/tmp/luci-indexcache` and restart
rpcd; reload LuCI. On older Lua-only LuCI, use the CGI API directly.

### Control API

Base URL: `http://<router>/cgi-bin/leakguard?t=<token>`

| action | meaning |
|---|---|
| `status` | current status JSON |
| `check` | run one check |
| `allow` | allow traffic for `ALLOW_SECONDS`; removes block |
| `block` | create a global block now |
| `direct` | mark OpenClash direct mode and remove block |
| `lg_get` | allow/block lists + DHCP leases |
| `lg_set` | replace `allow_ips` / `block_ips` |

Example:

```sh
TOKEN=$(cat /etc/leakguard.token)   # run on the router
curl -H "Authorization: Bearer $TOKEN" "http://127.0.0.1/cgi-bin/leakguard?action=status"
```

### Offline tests & mutation self-verification

```sh
sh test_leakguard.sh
sh test_mutations.sh
sh vps/test-build-multi-source.sh
```

### Upgrade

Re-run the installer over the existing installation. The token, config, and
device lists are preserved. Then restart:

```sh
/etc/init.d/leakguard restart
```

### Uninstall

```sh
sh uninstall.sh
```

This removes binaries/API and disables the service. `/etc/leakguard.conf`,
`/etc/leakguard.token`, and device lists are preserved; delete them explicitly
if you no longer need them.

### Troubleshooting

| Symptom | Check |
|---|---|
| API 404 | uhttpd document root/CGI config; try both `/www` and `/www-control` |
| API 403/empty | token mismatch; token file is 0600 |
| check says `UNKNOWN` | daemon has not run; run `leakguard check` |
| `nft: command not found` | install nftables; rerun dry-run first |
| DNS/egress check wrong | confirm `WAN_IF`, `LAN_IF`, `DNS_PORT`, OpenClash/proxy state |
| No device list changes | call `lg_set`, then `check`/restart; verify `/etc/leakguard/*_ips` |

### Security

- Start in dry-run.
- Never expose the CGI endpoint to the internet.
- Keep a local console/physical recovery path before enabling live blocking.
- A single DNS/egress oracle is a heuristic, not proof of leak-free operation.
- Token and config files should remain `0600`.

### License

MIT. See [`LICENSE`](LICENSE).

---

## 简体中文

### 项目是什么

LeakGuard 是 OpenClash 的独立出口/DNS 一致性守护工具。本仓库明确**不包含
AdGuard Home、Android App、订阅管理和机场凭据**。

- 默认 `DRY_RUN=1`：只检测并写日志，不改 nftables。
- 支持 `AUTO_BLOCK=0`（只读告警模式）：上报 `LEAK` / `AWG_DOWN` 但不自动断网，仍允许手动阻断/放行。
- 支持内核 AmneziaWG（`AWG_IF=awgtest`）检测：OpenClash 停用时自动识别内核 AWG 握手与出口，握手缺失或陈旧超过 300 秒上报 `AWG_DOWN` 且不自动阻断。
- `DRY_RUN=0` 且 `AUTO_BLOCK=1`：持续不一致超过 `GRACE_SECONDS` 后可创建
  `inet leakguard` 的 forward drop。
- 设备名单：
  - `/etc/leakguard/allow_ips`：永不被自动断网；
  - `/etc/leakguard/block_ips`：始终禁止 WAN，优先级更高。
- 控制 API（优先 `Authorization: Bearer <token>` 或 `X-OC-Token` 请求头，兼容 `?t=<token>`）：`status`、`check`、`allow`、`block`、`direct`、`lg_get`、`lg_set`。

### 重要范围 / App 兼容性

独立版 API 安装在 `/cgi-bin/leakguard`，只提供 LeakGuard 动作。它**不是**
[OpenClash Link Android App](https://github.com/XHR666/openclash-link-android)
使用的完整 `/cgi-bin/oc` 后端。要使用 App 的全部控制功能，请安装 App 仓库
里的 `router/`。独立版适合脚本、curl 或自建客户端。

### 自建 VPS（可选）

本仓库还包含一个通用的 sing-box VPS 部署模块 [`vps/`](vps/README.md)，
用于 Hysteria2 + VLESS-Reality；它与 LeakGuard 本体独立，不含商家凭据。

### 运行前提

- OpenWrt，包含 `nft`、`curl`、`jsonfilter`、`uci`，以及 `dig`（缺少 `bind-dig` 时自动回退到 BusyBox `nslookup`）。
- 已安装 OpenClash；LeakGuard 会读取 `openclash.config.proxy_mode` 和
  `/tmp/oc-direct.active`。
- uhttpd 开启 CGI；安装脚本会自动识别 `/www` 或 `/www-control` 根目录。
- 在 `/etc/leakguard.conf` 中填写正确的 WAN/LAN 接口名。
- 路由器 root SSH。

常见 OpenWrt 依赖安装（包名随版本略有差异）：

```sh
opkg update
opkg install curl bind-dig
# OpenWrt 21.02+ 通常已带 nftables/jsonfilter/uhttpd
```

### 安装

从 Release tar 包：

```sh
scp leakguard-openwrt-1.2.1.tar.gz root@192.168.1.1:/tmp/
ssh root@192.168.1.1 '
  cd /tmp &&
  tar xzf leakguard-openwrt-1.2.1.tar.gz &&
  cd leakguard-openwrt-1.2.1 &&
  sh install.sh
'
```

或从 git 检出：

```sh
scp -r leakguard-openwrt root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/leakguard-openwrt/install.sh'
```

安装脚本会：

- 复制 `/usr/sbin/leakguard`；
- 创建 `/etc/leakguard.conf`、`/etc/leakguard.token` 和空的允许/阻断名单；
- 复制 CGI 到检测到的 uhttpd `cgi-bin/leakguard`；
- 启用 init 服务；
- **默认不启动守护进程、不修改 nftables**，除非加 `--start`。

安装后立即以 dry-run 启动：

```sh
sh install.sh --start
```

读取 token（不要提交或发到公开处）：

```sh
cat /etc/leakguard.token
```

### 配置

编辑 `/etc/leakguard.conf`：

```ini
WAN_IF=eth1
LAN_IF=br-lan
DNS_PORT=5353
CHECK_INTERVAL=10
GRACE_SECONDS=30
ALLOW_SECONDS=600
DRY_RUN=1
REQUIRE_PROXY=1
```

- `WAN_IF`/`LAN_IF`：用 `ip route`/`ip link` 确认。
- `DRY_RUN=1`：第一次务必从 dry-run 开始。
- `REQUIRE_PROXY=1`：代理开启时，CN 出口会被视为泄漏。

### 第一次运行（dry-run）

```sh
/usr/sbin/leakguard check
cat /tmp/leakguard/status.json
tail -n 50 /tmp/leakguard/leakguard.log
nft list tables | grep leakguard || echo "没有 nft 表（dry-run 预期）"
```

状态 JSON 包含出口 IP/DNS、`dry_run`，以及从 OpenClash/Mihomo 外部控制 API
（`127.0.0.1:<openclash.config.cn_port>`，默认 9090）读取的当前代理链路：

- `proxy_source`：`self_vps`、`airport`、`direct` 或 `unknown`；
- `proxy_source_label`：来源中文标签（`自建 VPS`、`机场`、`直连`、`未知`）；
- `proxy_chain`：所选链路，例如 `Main-Select → VPS-Select → VPS-Hy2`；
- `proxy_node`：最终节点名；
- `proxy_type`：节点类型（如 `hysteria2`、`vmess`），取不到时为空。

链路经过 VPS 选择组、节点名含 `VPS`，或最终节点列在
`/etc/openclash/vps-nodes.yaml` 中时标记为 `self_vps`；其他已解析的非直连
代理节点标记为 `airport`。控制器密钥读取
`openclash.config.dashboard_password`（回退读取当前 OpenClash YAML 配置中的
`secret:` 字段，绝不把 `/etc/leakguard.token` 发送给 Clash API），查询
超时为 3 秒；控制器不可用或拒绝请求时这些字段保持 `unknown`，其余状态仍
正常写入。LuCI 页面会显示来源、链路、节点和类型。

### 正式 fail-closed

只有在确认 dry-run 证据、并准备好恢复路径后：

```sh
sed -i 's/^DRY_RUN=.*/DRY_RUN=0/' /etc/leakguard.conf
/etc/init.d/leakguard start
```

立即回滚：

```sh
/etc/init.d/leakguard stop
nft delete table inet leakguard 2>/dev/null || true
```

全局阻断会断开所有未被允许的 LAN → WAN 转发；路由器的 SSH/控制 API 仍
可通过路由器本身访问。

### 设备名单

- `allow_ips`：不允许被自动断网的设备。
- `block_ips`：始终禁止 WAN，优先于 allow。

通过 API：

```sh
curl 'http://192.168.1.1/cgi-bin/leakguard?t=TOKEN&action=lg_get'
curl 'http://192.168.1.1/cgi-bin/leakguard?t=TOKEN&action=lg_set&allow_ips=192.168.1.10&block_ips=192.168.1.20'
```

### LuCI 侧边栏

在 OpenWrt 21.02+ 的 LuCI JS 上，安装脚本会新增
**服务 → LeakGuard** 页面，可查看状态、token、DHCP 租约、日志，并执行
检查/放行/阻断。打开：

`http://<路由器>/cgi-bin/luci/admin/services/leakguard`

如果菜单没出现，清理 `/tmp/luci-indexcache` 并重启 rpcd，再刷新 LuCI。
更老的纯 Lua LuCI 请直接使用 CGI API。

### 控制 API

基础地址：`http://<router>/cgi-bin/leakguard?t=<token>`

| action | 含义 |
|---|---|
| `status` | 当前状态 JSON |
| `check` | 立即检测一次 |
| `allow` | 在 `ALLOW_SECONDS` 内放行并移除阻断 |
| `block` | 立即创建全局阻断 |
| `direct` | 标记 OpenClash 直连模式并移除阻断 |
| `lg_get` | 允许/阻断名单 + DHCP 租约 |
| `lg_set` | 替换 `allow_ips` / `block_ips` |

### 升级

对现有安装重新运行安装脚本；token、配置和名单会保留。然后重启：

```sh
/etc/init.d/leakguard restart
```

### 卸载

```sh
sh uninstall.sh
```

会移除二进制/API 并禁用服务；`/etc/leakguard.conf`、token 和设备名单保留，
如不再需要请自行删除。

### 常见问题

| 现象 | 检查 |
|---|---|
| API 404 | uhttpd 根目录/CGI 配置；尝试 `/www` 与 `/www-control` |
| API 403/空 | token 不匹配；token 文件权限 0600 |
| `UNKNOWN` | 守护进程还没运行；先执行 `leakguard check` |
| `nft: command not found` | 安装 nftables，先回 dry-run |
| DNS/出口检测不对 | 确认 `WAN_IF`、`LAN_IF`、`DNS_PORT`、OpenClash 状态 |
| 名单不生效 | 调用 `lg_set` 后执行 `check`/重启，检查 `/etc/leakguard/*_ips` |

### 安全

- 必须从 dry-run 开始。
- 不要把 CGI 暴露到公网。
- 开 live blocking 前保留本地 console/物理恢复路径。
- 单一 DNS/出口观测是启发式，不是无泄漏保证。
- token 和配置保持 `0600`。

### 许可证

MIT，见 [`LICENSE`](LICENSE)。
