#!/bin/bash
# 清空 ASM 盘头（重装 GI 前用）。只在一个节点执行。
source /stage/rac.conf
for d in $(ls $DISKDISCOVERYSTRING); do
  echo "wipe $d"
  dd if=/dev/zero of=$d bs=1M count=100 oflag=direct status=none
done
