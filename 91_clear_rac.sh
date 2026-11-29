#!/bin/bash

source /stage/rac.conf

# 先停掉并反配置 CRS（root.sh 执行过、哪怕失败了也要做），否则进程和 systemd 服务还在
if [ -x ${GI_HOME}/crs/install/rootcrs.sh ] && [ -e /etc/oracle/olr.loc ]; then
  ${GI_HOME}/crs/install/rootcrs.sh -deconfig -force
fi
systemctl stop oracle-ohasd.service ohasd.service 2>/dev/null
systemctl disable oracle-ohasd.service ohasd.service 2>/dev/null
rm -f /etc/systemd/system/oracle-ohasd.service /etc/systemd/system/ohasd.service \
      /etc/systemd/system/*.wants/oracle-ohasd.service /etc/systemd/system/*.wants/ohasd.service
systemctl daemon-reload
pkill -9 -u grid 2>/dev/null; pkill -9 -u oracle 2>/dev/null

# 只删 Oracle 软件目录（GI_BASE 的上级，默认 /u01/app），不删整个 /u01（生产上 /u01 可能是挂载点或另有用途）
app_dir=$(dirname "$GI_BASE")
case $app_dir in /|/u01|/opt|/usr|/home) echo "refuse to remove $app_dir"; exit 1 ;; esac
rm -rf "$app_dir" "$GI_HOME" "$DB_HOME" "$ORA_INVENTORY"
rm -rf /etc/oratab /etc/oraInst* /etc/oracle
rm -rf /etc/init.d/ohas*  /etc/init.d/init.ohasd
rm -rf /stage/patch

rm -rf /tmp/.oracle
rm -rf /var/tmp/.oracle
rm -rf /tmp/ora*
rm -rf /tmp/CVU*
rm -rf /tmp/Ora*
rm -rf /tmp/hsperfdata*


