# IPv6 一键批量绑定工具

一键命令（root 执行，运行时填写生成数量）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/qn20180601/ipv6-bind-tool/main/bind-ipv6.sh)
```

# IPv6 批量绑定流程说明

2026-12-26 在 EDIS 西班牙 VPS（151.236.23.37，Debian 13）实测通过：1000 个 IPv6 全部可用。

## 前提条件（缺一不可）

1. VPS 自带大前缀 IPv6，如 `2a00:1d70:ed15:acba::1/48`
2. 服务商把整个 /48 路由到这台机器（不是只给单个地址）
3. 系统已有 IPv6 默认路由（`ip -6 route` 能看到 default via 网关）
   - 本次网关是 `2a00:1d70:ed15::1`，netplan + systemd-networkd 自动配置
   - 若无默认路由，先查 netplan 配置或问服务商要网关

## 手动流程（本次实际步骤）

1. 登录 VPS，检查现状：
   - `ip -6 addr` — 确认网卡名（本次 ens3）和现有地址
   - `ip -6 route` — 确认默认路由和网关
   - `ping6 -c2 2606:4700:4700::1111` — 确认 IPv6 出网正常
2. 先试绑一个并验证出网源地址：
   - `ip addr add 2a00:1d70:ed15:acba::2/48 dev ens3`
   - `curl -6 --interface 2a00:1d70:ed15:acba::2 https://api64.ipify.org`
   - 返回的正是 ::2，说明前缀已路由、无源地址过滤，可以批量
3. 批量绑定（序号十进制转十六进制，::2 到 ::3e9 共 1000 个）：
   ```bash
   for i in $(seq 2 1001); do
     ip addr add 2a00:1d70:ed15:acba::$(printf '%x' $i)/48 dev ens3 2>/dev/null || true
   done
   ```
4. 验证数量：
   - `ip -6 addr show ens3 | grep -c inet6` → 1002（含原 ::1 和 fe80）
   - `hostname -I | wc -w` → 1002（1 个 IPv4 + 1001 个 IPv6）
5. 持久化（重启不丢）：把第 3 步循环写成 `/usr/local/sbin/bind-ipv6-run.sh`，
   再建 systemd oneshot 服务 `bind-ipv6.service`（After=network-online.target），
   `systemctl enable` 后开机自动重新绑定。

## 一键工具

`bind-ipv6.sh` 已把上面全部自动化：自动检测网卡/前缀 → 试绑验证 → 批量绑定 → 开机恢复。

用法（在新 VPS 上 root 执行）：
```bash
bash bind-ipv6.sh          # 默认绑 1000 个，从 ::2 起
bash bind-ipv6.sh 500 2    # 绑 500 个
```

注意：
- 试绑验证不过会自动停止，不会盲目批量（多半是服务商没路由整个前缀）
- 地址序号是十进制转十六进制：第 1000 个是 ::3e9，不是 ::1000
- 换 VPS 时前缀/网卡自动识别，无需改脚本
- 卸载：`systemctl disable bind-ipv6` 后重启，或手动 `ip addr del` 逐个删
