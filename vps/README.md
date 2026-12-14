# Self-hosted sing-box VPS

[English](#english) · [简体中文](#简体中文)

A generic, parameterized deployment for a fresh Debian/Ubuntu VPS:
**Hysteria2 (primary) + VLESS-Reality (backup)** with UFW and a ready-to-import
Clash/Mihomo node file. It contains **no provider IP, password, UUID, private
key, or subscription URL**.

## English

### What it creates

- `sing-box` Hysteria2 inbound, UDP `8443` by default, self-signed TLS
- `sing-box` VLESS-Reality inbound, TCP `443` by default, XTLS Vision flow
- UFW default-deny incoming, allowing the current SSH port, `443/tcp`, `8443/udp`
- IPv6 disabled by default (`DISABLE_IPV6=1`) to avoid AAAA leaks
- `/root/sing-box-secrets.env` (0600) and `/root/clash-nodes.yaml` (0600)

### Requirements

- Fresh Debian 12/Ubuntu 22.04+ VPS, root SSH
- Public IPv4
- Ports 443/tcp and 8443/udp available
- Inbound UDP not blocked by the provider
- A local DNS/egress test plan

### Deploy

```sh
scp install-singbox.sh root@203.0.113.10:/root/
ssh root@203.0.113.10
HY2_PORT=8443 VLESS_PORT=443 NODE_PREFIX=VPS sh /root/install-singbox.sh
```

Optional:

```sh
SERVER_ADDR=203.0.113.10 \
HY2_SNI=www.bing.com \
REALITY_SNI=www.microsoft.com \
DISABLE_IPV6=1 \
sh install-singbox.sh
```

Do not use the example IP as a real address. The script auto-detects the
public IPv4 unless `SERVER_ADDR` is set.

### Verify

On the VPS:

```sh
systemctl status sing-box --no-pager
ss -lntup | grep -E '443|8443'
sing-box check -c /etc/sing-box/config.json
ufw status verbose
```

From a client, import `clash-nodes.yaml` and test **each node separately**.
Do not rely on a single `url-test` result; a UDP/TCP path can fail independently.

```sh
curl -sS --max-time 10 -x http://<router>:7890 https://ifconfig.me
```

The response should be the VPS public IP, not the local ISP address.

### Re-apply after a subscription update

### Re-apply after a subscription update

OpenClash regenerates the config when the subscription updates. Re-merge the
two generated nodes and the manual AI group instead of editing the live file
by hand:

```sh
python3 merge-openclash.py --config config.yaml --nodes clash-nodes.yaml \
  --output config.merged.yaml
```

Review `config.merged.yaml`, back up the live config, then replace it and restart
OpenClash. `merge-openclash.py` writes mode 0600 and never prints credentials.

### Multi-source switching

Use `build-multi-source.py` when users may have **an airport only**, **a VPS
only**, **both**, or **several airports/VPSs**. It creates:

- `<source>-Select` for every source
- `Main-Select` when there is more than one source
- `AI-VPS-Select` only when `--ai-source` is given

The user switches sources in the OpenClash/Clash UI; the final rule points at
the selected source. Leave `Main-Select` in `select` mode; do not convert it
to `url-test`/`fallback` if AI egress must stay fixed.

```sh
# airport only
python3 build-multi-source.py --source airport=airport.yaml --output out.yaml

# VPS only
python3 build-multi-source.py --source vps=clash-nodes.yaml --output out.yaml

# both, VPS default, AI pinned to VPS
python3 build-multi-source.py \
  --source airport=airport.yaml --source vps=clash-nodes.yaml \
  --ai-source vps --default-source vps --output out.yaml

# multiple sources
python3 build-multi-source.py \
  --source airport1=a1.yaml --source airport2=a2.yaml \
  --source vps1=v1.yaml --source vps2=v2.yaml \
  --default-source vps1 --ai-source vps1 --output out.yaml

sh test-build-multi-source.sh
```

The output contains source credentials: keep it `0600`, never commit it.

### Live router verification

Run on the router (or via SSH) with values supplied by the environment; the
script never embeds IPs, controller secrets, or proxy credentials:

```sh
CLASH_API=http://127.0.0.1:9090 CLASH_SECRET=... \
PROXY_URL=http://127.0.0.1:7890 VPS_IP=203.0.113.10 \
sh verify-router.sh
```

It checks that `Main-Select` can switch to the VPS source, compares the
observed egress with `VPS_IP`, checks the AI trace egress, and restores the
previous `Main-Select` value on exit.

### OpenClash / Mihomo integration

1. Merge the two generated proxies into your config.
2. Merge [`clash-ai-rules.yaml`](clash-ai-rules.yaml).
3. Set the `AI-VPS` group to one node manually. **Do not change it to
   `url-test` or `fallback`**; the AI egress IP must not move.
4. Place the AI rules before broad/domestic rules.
5. Keep DNS Fake-IP/TUN/UDP settings consistent with your router; verify DNS
   and WebRTC independently.

### Global mode

Mihomo global mode ignores rules and uses the built-in `GLOBAL` selector; a
persisted `GLOBAL` choice may still point at an old airport. The Android app
pins `GLOBAL` to `VPS-Select` on connect/switch in global mode, and the router
backend does the same. Older clients must select `GLOBAL -> VPS-Select`
manually before testing WebRTC.

### TLS RTT vs TCP RTT

An L4 proxy terminates TCP at the local/exit proxy while TLS stays end-to-end,
so measured TCP RTT can differ from TLS RTT. Detectors such as Whoer treat that
difference as an "L4 relay" signal, not as proof that TLS is decrypted. A real
MITM would fail certificate validation unless a trusted root was installed.
Hysteria2/VLESS/TProxy cannot remove this signal; an L3 tunnel (WireGuard) or
direct connection is required if that check must pass.

### Security notes

- Hysteria2 uses a self-signed certificate; clients must verify/accept the
  certificate deliberately (`skip-cert-verify: true` in the generated node).
- Keep `/root/clash-nodes.yaml` and `/root/sing-box-secrets.env` at mode 0600.
- Never commit them.
- Restrict the provider account and SSH key; the control token is separate.
- UFW permits the current SSH port by reading `SSH_CONNECTION`; if you run the
  script without that variable, it falls back to 22.
- The script does not disable SSH password authentication. Do that separately
  after confirming key login.
- This is for personal use only; do not share the node credentials.

### Rollback

```sh
systemctl disable --now sing-box
ufw delete allow 443/tcp
ufw delete allow 8443/udp
rm -f /etc/sing-box/config.json /root/clash-nodes.yaml /root/sing-box-secrets.env
```

## 简体中文

一份通用、参数化的 Debian/Ubuntu VPS 部署脚本：**Hysteria2 主力 +
VLESS-Reality 备用**，自动生成 UFW 规则和可导入 Clash/Mihomo 的节点 YAML。
不包含任何商家 IP、密码、UUID、私钥或订阅地址。

### 生成内容

- Hysteria2：默认 UDP `8443`，自签 TLS
- VLESS-Reality：默认 TCP `443`，XTLS Vision
- UFW：默认拒绝入站，只放行当前 SSH 端口、`443/tcp`、`8443/udp`
- 默认关闭 IPv6（`DISABLE_IPV6=1`），避免 AAAA 泄漏
- `/root/sing-box-secrets.env`（0600）
- `/root/clash-nodes.yaml`（0600）

### 部署

```sh
scp install-singbox.sh root@203.0.113.10:/root/
ssh root@203.0.113.10
HY2_PORT=8443 VLESS_PORT=443 NODE_PREFIX=VPS sh /root/install-singbox.sh
```

可选变量：

```sh
SERVER_ADDR=203.0.113.10 \
HY2_SNI=www.bing.com \
REALITY_SNI=www.microsoft.com \
DISABLE_IPV6=1 \
sh install-singbox.sh
```

不要直接使用示例 IP；默认会自动检测公网 IPv4。

### 验证

VPS 上：

```sh
systemctl status sing-box --no-pager
ss -lntup | grep -E '443|8443'
sing-box check -c /etc/sing-box/config.json
ufw status verbose
```

客户端导入 `clash-nodes.yaml` 后，**分别测试两条节点**，不要只看一次
`url-test`；UDP 和 TCP 路径可能独立失败。

### OpenClash / Mihomo 接入

1. 合并生成的两个 proxies；
2. 合并 [`clash-ai-rules.yaml`](clash-ai-rules.yaml)；
3. `AI-VPS` 组手动选节点，**不要改成 `url-test`/`fallback`**，避免 AI 出口
   IP 漂移；
4. 把 AI 规则放在宽泛/国内规则前面；
5. TUN、DNS、UDP 设置与路由器现有配置保持一致，并独立验证 DNS/WebRTC。

### 安全

- Hysteria2 使用自签证书，客户端生成节点里会带 `skip-cert-verify: true`；
  这是明确接受自签证书，不是跳过所有 TLS。
- `clash-nodes.yaml`、`sing-box-secrets.env` 保持 0600，绝不入库。
- 不要分享节点；只用于个人。
- 脚本不会自动关闭 SSH 密码登录；确认 key 登录正常后再单独关闭。
- 回滚见上。

