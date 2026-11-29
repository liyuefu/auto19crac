#!/usr/bin/env bash
# 创建 RAC 共享盘（raw + 全量预分配），可重复执行。
# 新建节点时 13_create_vm.sh 会自动挂上；对已存在的节点，本脚本补挂缺失的共享盘（开机热插 + 持久化）。
source "$(dirname "$0")/lib.sh"

virsh pool-info "$SHARED_POOL" &>/dev/null || die "存储池 $SHARED_POOL 不存在，先执行 11_host_prep.sh"

# 1. 创建共享盘（raw，allocation=capacity 即预分配；共享盘不能用 qcow2）
for item in "${SHARED_DISKS[@]}"; do
  name=${item%%:*}; size=${item##*:}
  if virsh vol-info --pool "$SHARED_POOL" "$name.raw" &>/dev/null; then
    log "已存在: $SHARED_DIR/$name.raw"
  else
    virsh vol-create-as "$SHARED_POOL" "$name.raw" "${size}G" --allocation "${size}G" --format raw >/dev/null
    log "已创建: $SHARED_DIR/$name.raw (${size}G)"
  fi
done

# 2. 给已存在的节点补挂
for vm in $(node_names); do
  vm_exists "$vm" || continue
  flags="--config"; [[ $(virsh domstate "$vm") == running ]] && flags="--config --live"
  for item in "${SHARED_DISKS[@]}"; do
    name=${item%%:*}; f="$SHARED_DIR/$name.raw"
    virsh domblklist "$vm" | grep -q "$f" && continue
    used=$(virsh domblklist "$vm" | awk 'NR>2{print $1}')
    tgt=""; for l in {a..z}; do grep -qx "sd$l" <<<"$used" || { tgt=sd$l; break; }; done
    [[ -n $tgt ]] || die "[$vm] 没有空闲的 sd 盘符"
    xml=$(mktemp)
    cat > "$xml" <<XML
<disk type='file' device='disk'>
  <driver name='qemu' type='raw' cache='none' io='native'/>
  <source file='$f'/>
  <target dev='$tgt' bus='scsi'/>
  <serial>$name</serial>
  <shareable/>
</disk>
XML
    virsh attach-device "$vm" "$xml" $flags >/dev/null; rm -f "$xml"
    log "[$vm] 挂载 $name -> $tgt"
  done
done
