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

gi_part=$(echo "$GI_BASE" | cut -d'/' -f2)
db_part=$(echo "$DB_BASE" | cut -d'/' -f2)
rm -rf "/$gi_part"
rm -rf "/$db_part"
rm -rf /etc/oratab /etc/oraInst* /etc/oracle
rm -rf /etc/init.d/ohas*  /etc/init.d/init.ohasd
rm -rf /stage/patch

rm -rf /tmp/.oracle
rm -rf /var/tmp/.oracle
rm -rf /tmp/ora*
rm -rf /tmp/CVU*
rm -rf /tmp/Ora*
rm -rf /tmp/hsperfdata*


