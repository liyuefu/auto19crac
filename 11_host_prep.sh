#!/usr/bin/env bash
# 宿主机准备（Manjaro，执行一次即可，可重复执行）：
#   安装 KVM/libvirt、私网、存储池、在 default 网络的 dnsmasq 里登记节点/VIP 的 DNS 和节点/VIP/SCAN 的 DHCP 保留（SCAN 只在节点 /etc/hosts 解析）
source "$(dirname "$0")/lib.sh"

grep -Eq 'vmx|svm' /proc/cpuinfo || die "CPU 未开启虚拟化(VT-x/AMD-V)"

# 1. 软件包（已装则跳过）
need=()
for p in qemu-full libvirt virt-install dnsmasq edk2-ovmf swtpm libosinfo openssl; do
  pacman -Qq "$p" &>/dev/null || need+=("$p")
done
((${#need[@]})) && sudo pacman -S --needed --noconfirm "${need[@]}"

systemctl is-active -q libvirtd && systemctl is-enabled -q libvirtd || sudo systemctl enable --now libvirtd.service
id -nG | grep -qw libvirt || { sudo usermod -aG libvirt "$USER"; die "已把 $USER 加入 libvirt 组，请重新登录后再执行"; }

# 2. 配置冲突检查：名称/路径/网段与宿主机上已有的 libvirt 资源撞了就直接报错，不去改别人的资源
[[ $ENV_NAME =~ ^[A-Za-z0-9-]+$ ]] || die "ENV_NAME=$ENV_NAME 只能含字母数字和 -"
(( ${#PRIV_BRIDGE} <= 15 )) || die "PRIV_BRIDGE=$PRIV_BRIDGE 超过 15 字符，缩短 ENV_NAME"
pool_path() { virsh pool-dumpxml "$1" | sed -n 's:.*<path>\(.*\)</path>.*:\1:p' | head -1; }
for pd in "$IMG_POOL:$IMG_DIR" "$SHARED_POOL:$SHARED_DIR"; do
  pn=${pd%%:*} dir=${pd#*:}
  for other in $(virsh pool-list --all --name); do
    p=$(pool_path "$other")
    [[ $other == "$pn" && $p != "$dir" ]] && die "存储池 $pn 已存在但指向 $p（配置为 $dir）。换 ENV_NAME，或确认无用后 virsh pool-undefine $pn"
    [[ $other != "$pn" && $p == "$dir" ]] && die "目录 $dir 已被存储池 $other 使用。换 ENV_NAME，或确认无用后 virsh pool-undefine $other"
  done
done
for other in $(virsh net-list --all --name); do
  x=$(virsh net-dumpxml "$other")
  if [[ $other == "$PRIV_NET" ]]; then
    grep -q "address='${PRIV_PREFIX}.1'" <<<"$x" || die "网络 $PRIV_NET 已存在但网段不是 ${PRIV_PREFIX}.0/24"
    continue
  fi
  grep -q "bridge name='$PRIV_BRIDGE'" <<<"$x" && die "网桥 $PRIV_BRIDGE 已被网络 $other 使用，换 ENV_NAME"
  grep -q "ip address='${PRIV_PREFIX}.1'" <<<"$x" && die "私网网段 ${PRIV_PREFIX}.0/24 已被网络 $other 使用，改 PRIV_PREFIX，或确认无用后 virsh net-destroy $other; virsh net-undefine $other"
done

# 3. 网络
virsh net-info default &>/dev/null || die "libvirt default 网络不存在"
virsh net-autostart default >/dev/null
virsh net-start default 2>/dev/null || true

if ! virsh net-info "$PRIV_NET" &>/dev/null; then
  xml=$(mktemp)
  cat > "$xml" <<XML
<network>
  <name>${PRIV_NET}</name>
  <bridge name='${PRIV_BRIDGE}' stp='on' delay='0'/>
  <mtu size='9000'/>
  <ip address='${PRIV_PREFIX}.1' netmask='255.255.255.0'/>
</network>
XML
  virsh net-define "$xml"; rm -f "$xml"
fi
virsh net-autostart "$PRIV_NET" >/dev/null
virsh net-start "$PRIV_NET" 2>/dev/null || true

# 4. default 网络：DHCP 保留（防止节点/VIP/SCAN 的 IP 被分给别的虚拟机）+ DNS 记录
#    IP 已被别的名字（例如旧环境的 ol96n1）占用时默认报错；确认旧环境已删除后用 REPLACE_DNS=1 覆盖
netxml() { virsh net-dumpxml default; }
net_upd() {  # net_upd add|delete <section> <xml>
  virsh net-update default "$1" "$2" "$3" --live --config >/dev/null
}
stale() {  # what old new
  [[ ${REPLACE_DNS:-} == 1 ]] || die "default 网络里 $1 已登记为 [$2]，与本环境 [$3] 冲突。
  改 rac.conf 的 IP/MAC，或确认旧环境已删除后执行: REPLACE_DNS=1 $0"
  log "替换旧记录 $1: [$2] -> [$3]"
}
dhcp_reserve() {  # mac ip name
  local mac=$1 ip=$2 name=$3 h
  # 同 IP 或同 MAC 的旧保留
  while read -r h; do
    [[ -n $h ]] || continue
    [[ $h == *"mac='$mac'"* && $h == *"ip='$ip'"* && $h == *"name='$name'"* ]] && return 0
    stale "DHCP $ip/$mac" "$h" "$name"
    net_upd delete ip-dhcp-host "$h"
  done < <(netxml | grep -oE "<host mac='[^']*'( name='[^']*')? ip='[^']*'/>" | grep -E "mac='$mac'|ip='$ip'")
  net_upd add ip-dhcp-host "<host mac='$mac' name='$name' ip='$ip'/>" && log "DHCP 保留 $ip -> $name"
}
dns_add() {  # ip name...
  local ip=$1; shift
  local hn="" old; for h in "$@"; do hn+="<hostname>$h</hostname>"; done
  old=$(netxml | sed -n '/<dns>/,/<\/dns>/p' | tr -d ' \n' | grep -oE "<hostip='$ip'>(<hostname>[^<]*</hostname>)+</host>" | sed 's/<hostip=/<host ip=/' || true)
  if [[ -n $old ]]; then
    [[ $old == "<host ip='$ip'>$hn</host>" ]] && return 0
    stale "DNS $ip" "$(sed 's/<[^>]*>/ /g' <<<"$old" | xargs)" "$*"
    net_upd delete dns-host "$old"
  fi
  net_upd add dns-host "<host ip='$ip'>$hn</host>" && log "DNS  $ip -> $*"
}

i=0
for n in "${NODES[@]}"; do
  read -r name pub priv vip pmac _ <<<"$n"
  dhcp_reserve "$pmac" "$pub" "$name"
  dhcp_reserve "52:54:00:96:ff:$(printf %02x $((0x10+i)))" "$vip" "$name-vip"
  dns_add "$pub" "$name.$DOMAIN" "$name"
  dns_add "$vip" "$name-vip.$DOMAIN" "$name-vip"
  i=$((i+1))
done
i=0
# SCAN：只做 DHCP 保留（防止 IP 被分给别的虚拟机），不登记 DNS；该 IP 上残留的旧 DNS 记录删掉
dhcp_reserve "52:54:00:96:ff:30" "$SCAN_IP" "$SCAN_NAME"
old=$(netxml | sed -n '/<dns>/,/<\/dns>/p' | tr -d ' \n' | grep -oE "<hostip='$SCAN_IP'>(<hostname>[^<]*</hostname>)+</host>" | sed 's/<hostip=/<host ip=/' || true)
if [[ -n $old ]]; then
  stale "DNS $SCAN_IP" "$(sed 's/<[^>]*>/ /g' <<<"$old" | xargs)" "(SCAN 不登记 DNS)"
  net_upd delete dns-host "$old"
fi

# 5. 目录与存储池（btrfs 上关闭 COW）
for d in "$IMG_DIR" "$SHARED_DIR" "$KS_DIR" "$LOG_DIR"; do
  [[ -d $d ]] || mkdir -p "$d" 2>/dev/null || sudo mkdir -p "$d"
done
for d in "$IMG_DIR" "$SHARED_DIR"; do
  [[ $(stat -f -c %T "$d") == btrfs ]] && ! lsattr -d "$d" | awk '{print $1}' | grep -q C && \
    sudo chattr +C "$d" && log "已对 $d 设置 nocow"
done
for d in "$KS_DIR" "$LOG_DIR"; do [[ -O $d ]] || sudo chown "$USER" "$d"; done

ensure_pool() {  # name dir（冲突已在第 2 步检查）
  if ! virsh pool-info "$1" &>/dev/null; then
    virsh pool-define-as "$1" dir --target "$2" >/dev/null
    virsh pool-autostart "$1" >/dev/null
  fi
  virsh pool-start "$1" 2>/dev/null || true
  virsh pool-refresh "$1" >/dev/null
}
ensure_pool "$IMG_POOL" "$IMG_DIR"
ensure_pool "$SHARED_POOL" "$SHARED_DIR"

virsh net-list --all
virsh pool-list --all
log "宿主机准备完成"
