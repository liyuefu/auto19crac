#!/bin/bash
# 节点1：用 asmca 建 DATA（DATA_DISK）和 FRA（ARCH_DISK）磁盘组，外部冗余。已存在的跳过。
source /stage/rac.conf

crt_dg() {  # name disk_pattern
  local name=$1 pat=$2 disks
  disks=$(ls -d $pat 2>/dev/null | paste -sd,)
  [ -n "$disks" ] || { echo -e "${ERROR}no disk match $pat"; return 1; }
  if su - grid -c "asmcmd lsdg $name" 2>/dev/null | grep -q "$name"; then
    echo -e "${INFO}diskgroup $name exists, skip"; return 0
  fi
  echo -e "${INFO}create diskgroup $name: $disks"
  su - grid -c "$GI_HOME/bin/asmca -silent -createDiskGroup -diskGroupName $name -diskList $disks -redundancy EXTERNAL \
    -compatible.asm 19.0.0.0 -compatible.rdbms 19.0.0.0 -compatible.advm 19.0.0.0"
}

crt_dg "$DATA_NAME" "$DATA_DISK" || exit 1
if [ -n "${ARCH_DISK:-}" ] && [ -n "${ARCH_NAME:-}" ]; then
  crt_dg "$ARCH_NAME" "$ARCH_DISK" || exit 1
fi
su - grid -c "asmcmd lsdg"
