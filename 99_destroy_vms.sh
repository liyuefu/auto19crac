#!/usr/bin/env bash
# 删除节点虚拟机及其系统盘（用于重装）。
#   ./99_destroy_vms.sh ol96n2                删除一个节点（共享盘保留）
#   ./99_destroy_vms.sh --all [--keep-shared] 删除全部节点及共享盘 [保留共享盘]
#     --all 删完节点后同时清理 11 建的环境资源：共享盘、私网 $PRIV_NET、default 网络里本环境的 DHCP 保留和 DNS 记录、
#     存储池 $IMG_POOL $SHARED_POOL（只 undefine，目录不删）；--keep-shared 时共享盘和 $SHARED_POOL 保留
#   ./99_destroy_vms.sh --shared              只删共享盘（节点必须都已删除）
#   YES=1 ./99_destroy_vms.sh --all     不提示确认
source "$(dirname "$0")/lib.sh"

vms=(); del_shared=0; all=0; keep_shared=0
for a in "$@"; do
  case $a in
    --all) all=1; mapfile -t -O "${#vms[@]}" vms < <(node_names) ;;
    --shared) del_shared=1 ;;
    --keep-shared) keep_shared=1 ;;
    *) get_node "$a"; vms+=("$a") ;;
  esac
done
((all && !keep_shared)) && del_shared=1
((keep_shared)) && del_shared=0
((${#vms[@]} || del_shared)) || die "用法: $0 <节点名...>|--all [--keep-shared]|--shared"

echo "将删除虚拟机: ${vms[*]:-无}（含系统盘）"
((del_shared)) && echo "将删除共享盘: ${SHARED_DISKS[*]}"
((all)) && echo "将清理环境资源: 网络 $PRIV_NET、default 网络中本环境的 DHCP/DNS 记录、存储池 $IMG_POOL$( ((del_shared)) && echo " $SHARED_POOL")"
if [[ ${YES:-} != 1 ]]; then read -rp "确认输入 yes: " ans; [[ $ans == yes ]] || die "已取消"; fi

for vm in "${vms[@]}"; do
  vm_exists "$vm" || { log "$vm 不存在"; continue; }
  virsh destroy "$vm" &>/dev/null || true
  # 只删系统盘，共享盘先从定义里解除
  for item in "${SHARED_DISKS[@]}"; do
    f=$SHARED_DIR/${item%%:*}.raw
    tgt=$(virsh domblklist "$vm" | awk -v f="$f" '$2==f{print $1}')
    [[ -n $tgt ]] && virsh detach-disk "$vm" "$tgt" --config >/dev/null
  done
  # 只删系统盘（不能用 --remove-all-storage：光驱里的 ISO 也在存储池里，会被一起删掉）
  os_disk=$(virsh domblklist "$vm" --details | awk '$2=="disk" && $3=="vda"{print $4}')
  virsh undefine "$vm" --nvram ${os_disk:+--storage "$os_disk"}
  log "已删除 $vm"
done

if ((del_shared)); then
  for vm in $(node_names); do vm_exists "$vm" && die "节点 $vm 仍存在，不能删除共享盘"; done
  virsh pool-refresh "$SHARED_POOL" &>/dev/null || true
  for item in "${SHARED_DISKS[@]}"; do
    f=$SHARED_DIR/${item%%:*}.raw
    # 存储池可能已被 undefine（如旧版脚本只删了池），此时直接删文件
    if virsh vol-delete --pool "$SHARED_POOL" "${item%%:*}.raw" &>/dev/null || { [[ -f $f ]] && rm -f "$f"; }; then
      log "已删除共享盘 ${item%%:*}"
    fi
  done
fi

# ---------- --all：清理 11_host_prep.sh 建的环境资源 ----------
((all)) || exit 0
for vm in $(node_names); do vm_exists "$vm" && die "节点 $vm 仍存在，不清理环境资源"; done

# 私网：没有别的虚拟机在用才删
if virsh net-info "$PRIV_NET" &>/dev/null; then
  users=$(for d in $(virsh list --all --name); do
    virsh domiflist "$d" | awk -v n="$PRIV_NET" -v d="$d" '$3==n{print d; exit}'; done)
  if [[ -n $users ]]; then
    log "网络 $PRIV_NET 仍被虚拟机使用（$(echo $users)），保留"
  else
    virsh net-destroy "$PRIV_NET" &>/dev/null || true
    virsh net-undefine "$PRIV_NET" >/dev/null && log "已删除网络 $PRIV_NET"
  fi
fi

# default 网络：只删名字和 IP 都与本环境一致的记录，别的环境的不动
net_del() { virsh net-update default delete "$1" "$2" --live --config >/dev/null; }
del_dhcp() {  # ip name
  local h
  while read -r h; do
    [[ -n $h ]] && net_del ip-dhcp-host "$h" && log "已删除 DHCP 保留 $1 -> $2"
  done < <(virsh net-dumpxml default | grep -oE "<host mac='[^']*' name='$2' ip='$1'/>" || true)
}
del_dns() {  # ip name...
  local ip=$1; shift
  local hn="" h old; for h in "$@"; do hn+="<hostname>$h</hostname>"; done
  old="<host ip='$ip'>$hn</host>"
  virsh net-dumpxml default | sed -n '/<dns>/,/<\/dns>/p' | tr -d ' \n' | grep -qF "<hostip='$ip'>$hn</host>" \
    && net_del dns-host "$old" && log "已删除 DNS $ip -> $*"
  return 0
}
for n in "${NODES[@]}"; do
  read -r name pub priv vip _ <<<"$n"
  del_dhcp "$pub" "$name"
  del_dhcp "$vip" "$name-vip"
  del_dns "$pub" "$name.$DOMAIN" "$name"
  del_dns "$vip" "$name-vip.$DOMAIN" "$name-vip"
done
del_dhcp "$SCAN_IP" "$SCAN_NAME"

# 存储池：只 undefine，不删目录和里面的文件
del_pool() {
  virsh pool-info "$1" &>/dev/null || return 0
  virsh pool-destroy "$1" &>/dev/null || true
  virsh pool-undefine "$1" >/dev/null && log "已删除存储池 $1（目录保留）"
}
del_pool "$IMG_POOL"
((del_shared)) && del_pool "$SHARED_POOL"
log "环境资源清理完成"
