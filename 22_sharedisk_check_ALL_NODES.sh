#!/bin/bash
# KVM 虚拟机用：共享盘在 kickstart 中已按磁盘 serial 生成 udev 规则
#   /dev/oracleasm/<OCR01|DATA01|FRA01...>，不需要分区。这里只做重新触发和检查。
source /stage/rac.conf

systemctl restart systemd-udevd
udevadm control --reload-rules
udevadm trigger --type=devices --action=change
sleep 2

rc=0
for pat in "$OCR_DISK" "$DATA_DISK"; do
  n=$(ls $pat 2>/dev/null | wc -l)
  [ "$n" -gt 0 ] || { echo -e "${ERROR}no disk match $pat"; rc=1; }
done
[ "$OCR_REDUNDANCY" = NORMAL ] && [ "$(ls $OCR_DISK 2>/dev/null | wc -l)" -lt 3 ] && { echo -e "${ERROR}NORMAL redundancy needs 3 OCR disks"; rc=1; }

for d in $(ls $DISKDISCOVERYSTRING 2>/dev/null); do
  o=$(stat -L -c '%U:%G %a' "$d")
  if [ "$o" != "grid:asmadmin 660" ]; then echo -e "${ERROR}$d owner/mode is $o"; rc=1; fi
done
ls -lL $DISKDISCOVERYSTRING
[ $rc -eq 0 ] && echo -e "${SUCCESS}shared disks OK on $(hostname -s)"
exit $rc
