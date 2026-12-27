#!/bin/bash
# 一键绑定 IPv6 地址工具 (Debian/Ubuntu)
# 用法: bash bind-ipv6.sh [数量] [起始序号]        # 绑定
#       bash bind-ipv6.sh del [数量] [起始序号]    # 删除之前绑定的地址
# 例:   bash bind-ipv6.sh 1000 2     # 绑定 ::2 起 1000 个(十进制序号)
#       bash bind-ipv6.sh del 1000 2 # 删除 ::2 起 1000 个, 并停掉开机自绑
# 前提: VPS 已有 /48(或更大)IPv6 前缀且服务商已路由到本机, 已有 IPv6 默认路由
set -e
MODE=add
if [ "$1" = "del" ] || [ "$1" = "delete" ] || [ "$1" = "remove" ]; then MODE=del; shift; fi
if [ -z "$1" ]; then
  echo "请选择操作:"
  echo "  1) 生成绑定 IPv6 地址"
  echo "  2) 卸载已生成的 IPv6 地址"
  read -p "输入 1 或 2 (默认 1): " CHOICE
  if [ "$CHOICE" = "2" ]; then MODE=del; fi
fi
COUNT=$1
START=${2:-2}
if [ -z "$COUNT" ]; then
  if [ "$MODE" = "del" ]; then
    read -p "要删除多少个 IPv6 地址？(默认 1000): " COUNT
  else
    read -p "要生成多少个 IPv6 地址？(默认 1000): " COUNT
  fi
  COUNT=${COUNT:-1000}
fi
case "$COUNT" in (*[!0-9]*|'') echo "错误: 数量必须是数字"; exit 1;; esac

# 1. 自动检测网卡和现有全局 IPv6 前缀
IFACE=$(ip -6 route show default | awk '{print $5}' | head -1)
[ -z "$IFACE" ] && IFACE=$(ip -o link show | awk -F': ' '$2!="lo"{print $2; exit}')
CUR=$(ip -6 addr show dev "$IFACE" scope global | awk '/inet6/{print $2}' | head -1)
if [ -z "$CUR" ]; then echo "错误: 网卡 $IFACE 上没有全局 IPv6 地址"; exit 1; fi
PREFIX=$(echo "$CUR" | cut -d/ -f1 | sed 's/::.*//')   # 如 2a00:1d70:ed15:acba
PLEN=$(echo "$CUR" | cut -d/ -f2)
if [ "$MODE" = "del" ]; then
  echo "网卡: $IFACE  前缀: ${PREFIX}::/${PLEN}  将删除 $COUNT 个地址 (序号 $START 起)"
  systemctl disable --now bind-ipv6.service bind-ipv6-1000.service 2>/dev/null || true
  rm -f /etc/systemd/system/bind-ipv6.service /etc/systemd/system/bind-ipv6-1000.service /usr/local/sbin/bind-ipv6-run.sh /usr/local/sbin/bind-ipv6-1000.sh
  systemctl daemon-reload 2>/dev/null || true
  for i in $(seq "$START" $((START+COUNT-1))); do
    ip addr del "${PREFIX}::$(printf '%x' "$i")/${PLEN}" dev "$IFACE" 2>/dev/null || true
  done
  echo "删除完成。当前 $IFACE 上 IPv6 地址数: $(ip -6 addr show dev $IFACE | grep -c inet6)"
  echo "hostname -I 总数: $(hostname -I | wc -w)"
  exit 0
fi
echo "网卡: $IFACE  前缀: ${PREFIX}::/${PLEN}  将绑定 $COUNT 个地址 (序号 $START 起)"

# 2. 先试绑一个并验证出网
FIRST=$(printf "%s::%x" "$PREFIX" "$START")
ip addr add "${FIRST}/${PLEN}" dev "$IFACE" 2>/dev/null || true
sleep 1
OUT=$(curl -6 -s -m 8 --interface "$FIRST" https://api64.ipify.org || true)
if [ "$OUT" != "$FIRST" ]; then
  echo "警告: 试绑地址 $FIRST 出网验证未通过 (返回: ${OUT:-无})"
  echo "可能原因: 服务商未路由整个前缀 / 无默认路由 / 源地址过滤。已停止批量绑定。"
  exit 1
fi
echo "试绑验证通过: $FIRST 出网正常"

# 3. 生成持久化脚本并批量绑定
cat > /usr/local/sbin/bind-ipv6-run.sh <<EOF
#!/bin/bash
for i in \$(seq $START $((START+COUNT-1))); do
  ip addr add ${PREFIX}::\$(printf '%x' \$i)/${PLEN} dev $IFACE 2>/dev/null || true
done
EOF
chmod +x /usr/local/sbin/bind-ipv6-run.sh
/usr/local/sbin/bind-ipv6-run.sh

# 4. 开机自动恢复 (systemd oneshot)
cat > /etc/systemd/system/bind-ipv6.service <<'EOF'
[Unit]
Description=Bind IPv6 addresses
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/bind-ipv6-run.sh
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable bind-ipv6.service >/dev/null 2>&1

echo "完成。当前 $IFACE 上 IPv6 地址数: $(ip -6 addr show dev $IFACE | grep -c inet6)"
echo "hostname -I 总数: $(hostname -I | wc -w)"
