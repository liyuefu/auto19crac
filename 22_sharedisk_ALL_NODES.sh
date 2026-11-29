#!/bin/bash
# 两节点：ASM 共享盘 udev 规则 → /dev/oracleasm/<名称>，grid:asmadmin 0660
#   节点1：按 rac.conf 的 ASM_DISKS 读出每块盘的唯一标识（dm 设备 DM_UUID，普通盘 ID_SERIAL），
#          生成 /stage/99-oracle-asmdevices.rules（00_install_rac.sh 再复制到节点2）
#   两节点：安装规则、触发 udev、检查
#   设备上已有文件系统/ASM/分区签名时退出；确认可覆盖：ASM_FORCE=1 ./00_install_rac.sh 22
source /stage/rac.conf
RULES=/stage/99-oracle-asmdevices.rules
DST=/etc/udev/rules.d/99-oracle-asmdevices.rules

udev_prop() { udevadm info --query=property --name="$1" | sed -n "s/^$2=//p"; }

if [ "$(hostname -s)" = "${NODE1_HOSTNAME}" ]; then
  rc=0; tmp=$(mktemp); ids=""
  echo "# 由 22_sharedisk_ALL_NODES.sh 生成 $(date '+%F %T')，两节点相同" > "$tmp"
  for item in "${ASM_DISKS[@]}"; do
    read -r name dev <<<"$item"
    [ -b "$dev" ] || { echo -e "${ERROR}$name: $dev 不是块设备"; rc=1; continue; }
    real=$(readlink -f "$dev"); k=$(basename "$real")
    if [ "$(lsblk -dno TYPE "$real")" = part ]; then echo -e "${ERROR}$name: $dev 是分区，请用整盘"; rc=1; continue; fi
    sig=$(blkid -p -o value -s TYPE "$real" 2>/dev/null; lsblk -no NAME "$real" | sed -n 2p)
    if [ -n "$sig" ] && [ "${ASM_FORCE:-}" != 1 ]; then
      echo -e "${ERROR}$name: $dev ($real) 已有签名/分区: $(echo $sig)。确认盘上没有在用数据后用 ASM_FORCE=1 重跑"; rc=1; continue
    fi
    case $k in
      dm-*)
        id=$(udev_prop "$real" DM_UUID)
        [ -n "$id" ] || { echo -e "${ERROR}$name: $dev 取不到 DM_UUID"; rc=1; continue; }
        echo "KERNEL==\"dm-*\", ENV{DM_UUID}==\"$id\", SYMLINK+=\"oracleasm/$name\", OWNER=\"$ASM_OWNER\", GROUP=\"$ASM_GROUP\", MODE=\"0660\"" >> "$tmp" ;;
      *)
        [ "$(udev_prop "$real" DM_MULTIPATH_DEVICE_PATH)" = 1 ] \
          && { echo -e "${ERROR}$name: $dev 是多路径的一条路径，请改用 /dev/mapper/<别名>"; rc=1; continue; }
        id=$(udev_prop "$real" ID_SERIAL)
        [ -n "$id" ] || { echo -e "${ERROR}$name: $dev 取不到 ID_SERIAL（虚拟化平台需开启磁盘 UUID/serial）"; rc=1; continue; }
        echo "KERNEL==\"sd*\", SUBSYSTEM==\"block\", ENV{DEVTYPE}==\"disk\", ENV{ID_SERIAL}==\"$id\", SYMLINK+=\"oracleasm/$name\", OWNER=\"$ASM_OWNER\", GROUP=\"$ASM_GROUP\", MODE=\"0660\"" >> "$tmp" ;;
    esac
    case " $ids " in *" $id "*) echo -e "${ERROR}$name: $dev 和前面的盘是同一个设备（$id）"; rc=1 ;; esac
    ids="$ids $id"
    echo -e "${INFO}$name: $dev ($real) -> $id"
  done
  [ $rc -eq 0 ] || { rm -f "$tmp"; exit 1; }
  mv "$tmp" "$RULES"; chmod 644 "$RULES"
fi

[ -f "$RULES" ] || { echo -e "${ERROR}$RULES 不存在（先在节点1执行 22）"; exit 1; }
[ -f "$DST" ] && ! cmp -s "$RULES" "$DST" && cp -p "$DST" "$DST.$(date +%y%m%d_%H%M%S)"
cp "$RULES" "$DST"
cat "$DST"

systemctl restart systemd-udevd   # 21 重建 asmadmin 后 udevd 缓存了旧的组 ID，必须重启
udevadm control --reload-rules
udevadm trigger --type=devices --action=change
udevadm settle
sleep 2

rc=0
for item in "${ASM_DISKS[@]}"; do
  read -r name dev <<<"$item"
  d=/dev/oracleasm/$name
  [ -e "$d" ] || { echo -e "${ERROR}$d 不存在（本节点看不到这块盘？）"; rc=1; continue; }
  o=$(stat -L -c '%U:%G %a' "$d")
  [ "$o" = "$ASM_OWNER:$ASM_GROUP 660" ] || { echo -e "${ERROR}$d owner/mode is $o"; rc=1; }
done
for pat in "$OCR_DISK" "$DATA_DISK"; do
  [ "$(ls $pat 2>/dev/null | wc -l)" -gt 0 ] || { echo -e "${ERROR}no disk match $pat"; rc=1; }
done
[ "$OCR_REDUNDANCY" = NORMAL ] && [ "$(ls $OCR_DISK 2>/dev/null | wc -l)" -lt 3 ] && { echo -e "${ERROR}NORMAL redundancy needs 3 OCR disks"; rc=1; }
ls -lL $DISKDISCOVERYSTRING
[ $rc -eq 0 ] && echo -e "${SUCCESS}shared disks OK on $(hostname -s)"
exit $rc
