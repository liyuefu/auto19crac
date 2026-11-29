#!/bin/bash
# 两节点：安装前检查（只读，不改系统）。由 00_install_rac.sh check 调用，也可在节点上单独执行
source /stage/rac.conf
rc=0
ok()   { echo -e "  OK   $*"; }
fail() { echo -e "  \033[1;31mFAIL\033[0m $*"; rc=1; }
warn() { echo -e "  \033[1;33mWARN\033[0m $*"; }
chk()  { if eval "$2" >/dev/null 2>&1; then ok "$1"; else fail "$1"; fi; }

me=$(hostname -s)
case $me in
  "$NODE1_HOSTNAME") MY_PUB=$NODE1_PUBLIC_IP; MY_PRIV=$NODE1_PRIV_IP ;;
  "$NODE2_HOSTNAME") MY_PUB=$NODE2_PUBLIC_IP; MY_PRIV=$NODE2_PRIV_IP ;;
  *) echo -e "${ERROR}hostname -s 为 $me，不在 rac.conf 的 NODES 中（$NODE1_HOSTNAME/$NODE2_HOSTNAME）"; exit 1 ;;
esac
echo "================ $me  $(. /etc/os-release; echo "$PRETTY_NAME")  $(uname -r) ================"

echo "[系统]"
OSVER=$(sed -n 's/^VERSION_ID="\{0,1\}\([0-9]*\).*/\1/p' /etc/os-release)
chk "OS 版本 $OSVER 为 7/8/9/10" "[[ $OSVER =~ ^(7|8|9|10)$ ]]"
[ "$OSVER" = 10 ] && [ "${GI_RU:-}" != 39467003 ] && warn "RHEL/OL 10 需要 19.32 及以上 RU，当前 GI_RU=$GI_RU"
mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
swap=$(awk '/SwapTotal/{print int($2/1024)}' /proc/meminfo)
chk "内存 ${mem}M >= 8G" "[ $mem -ge 7800 ]"
chk "swap ${swap}M >= 4G" "[ $swap -ge 4000 ]"
mkdir -p /u01 2>/dev/null
u01=$(df -BG --output=avail /u01 | tail -1 | tr -dc 0-9)
chk "/u01 可用 ${u01}G >= 50G" "[ $u01 -ge 50 ]"
tmp=$(df -BG --output=avail /tmp | tail -1 | tr -dc 0-9)
chk "/tmp 可用 ${tmp}G >= 1G" "[ $tmp -ge 1 ]"
chk "sshd 允许 root 登录（PermitRootLogin yes，24 配互信需要）" "sshd -T 2>/dev/null | grep -qi '^permitrootlogin yes'"
chk "umask 为 0022" "[ \$(umask) = 0022 ]"
[ -e /etc/oraInst.loc ] && fail "/etc/oraInst.loc 已存在：本机已装过 Oracle 软件，确认后先清理（21 会删除并重建 oracle/grid 用户）"
id oracle >/dev/null 2>&1 && warn "oracle 用户已存在，21 会删除并按固定 UID/GID 重建（含家目录）"
id grid   >/dev/null 2>&1 && warn "grid 用户已存在，21 会删除并按固定 UID/GID 重建（含家目录）"

echo "[软件源]"
if [ "$YUM_SOURCE" = system ]; then
  chk "系统 yum 源可用（YUM_SOURCE=system）" "yum -q makecache"
elif [ -n "${ISO:-}" ]; then
  if [ "$me" = "$NODE1_HOSTNAME" ]; then chk "ISO 存在: $ISO" "[ -f '$ISO' ]"; else ok "ISO 由 prep 复制到 /stage/$(basename "$ISO")"; fi
else
  chk "光驱 /dev/sr0 有介质（ISO 留空时使用）" "blkid /dev/sr0"
fi

echo "[网络]"
chk "公网网卡 $PUB_IF 上有 $MY_PUB"  "ip -o -4 addr show dev $PUB_IF | grep -qw $MY_PUB"
chk "私网网卡 $PRIV_IF 上有 $MY_PRIV" "ip -o -4 addr show dev $PRIV_IF | grep -qw $MY_PRIV"
for ifc in "$PUB_IF:$PUBLIC_SUBNET" "$PRIV_IF:$PRIVATE_SUBNET"; do
  dev=${ifc%%:*}; sub=${ifc#*:}
  net=$(ip -o -4 route show dev "$dev" scope link proto kernel 2>/dev/null | awk '{print $1}' | sed -n 1p)
  chk "$dev 所在网段 ${net:-?} 与 rac.conf 子网 $sub 一致" "[ '${net%/*}' = '$sub' ]"
done
for ip in $NODE1_PUBLIC_IP $NODE2_PUBLIC_IP $NODE1_PRIV_IP $NODE2_PRIV_IP; do
  chk "ping $ip" "ping -c1 -W2 $ip"
done
mtu=$(cat /sys/class/net/$PRIV_IF/mtu 2>/dev/null)
[ "${mtu:-0}" -ge 9000 ] && for ip in $NODE1_PRIV_IP $NODE2_PRIV_IP; do
  chk "私网 MTU $mtu 大包 ping $ip" "ping -c1 -W2 -M do -s $((mtu-28)) $ip"
done
for ip in $NODE1_VIP_IP $NODE2_VIP_IP ${SCAN_IP:-}; do
  if ping -c1 -W2 "$ip" >/dev/null 2>&1; then fail "VIP/SCAN $ip 已被占用（安装前不能有人用）"; else ok "VIP/SCAN $ip 未被占用"; fi
done
if [ -z "${SCAN_IP:-}" ]; then
  ips=$(getent ahostsv4 "$SCAN_NAME" | awk '{print $1}' | sort -u | xargs)
  chk "SCAN $SCAN_NAME DNS 解析: ${ips:-无}" "[ -n '$ips' ]"
fi

echo "[时间]"
if [ "$TIME_SYNC" = chrony ]; then
  chk "chronyd 运行中（TIME_SYNC=chrony）" "systemctl is-active chronyd"
  chronyc tracking 2>/dev/null | grep -E 'Reference ID|System time' | sed 's/^/       /'
fi
date '+       本机时间 %F %T %Z'

echo "[共享盘]"
for item in "${ASM_DISKS[@]}"; do
  read -r name dev <<<"$item"
  if [ ! -b "$dev" ]; then
    [ "$me" = "$NODE1_HOSTNAME" ] && fail "$name: $dev 不是块设备" || warn "$name: $dev 在本节点不存在（设备名可能与节点1不同，22 按唯一标识匹配）"
    continue
  fi
  real=$(readlink -f "$dev"); size=$(lsblk -dbno SIZE "$real" | awk '{printf "%.0fG", $1/1024/1024/1024}')
  sig=$(blkid -p -o value -s TYPE "$real" 2>/dev/null; lsblk -no NAME "$real" | sed -n 2p)
  if [ -n "$sig" ]; then
    warn "$name: $dev ($real $size) 已有签名/分区: $(echo $sig)，22 会拒绝（确认可覆盖用 ASM_FORCE=1）"
  else
    ok "$name: $dev ($real $size)"
  fi
done
[ "$OCR_REDUNDANCY" = NORMAL ] && [ "$(printf '%s\n' "${ASM_DISKS[@]}" | grep -c "^ *${OCR_NAME}")" -lt 3 ] \
  && fail "OCR_REDUNDANCY=NORMAL 需要 3 块 ${OCR_NAME}* 盘"

[ $rc -eq 0 ] && echo -e "${SUCCESS}precheck OK on $me" || echo -e "${ERROR}precheck FAILED on $me"
exit $rc
