#!/usr/bin/env bash
source /stage/setup.ini

DISKS=`ls -dm ${DISKDISCOVERYSTRING}`
DISKS=`echo $DISKS|tr -d ','`
DISKS=`echo $DISKS| sed -e "s#/dev/mapper/# #g" `

cat /dev/null  >/etc/udev/rules.d/12-dm-permissions.rules

for i in $DISKS;
do
echo "ENV{DM_NAME}==\"$i\", OWNER:=\"grid\", GROUP:=\"asmadmin\", MODE:=\"660\", SYMLINK+=\"/dev/mapper-\$env{DM_NAME}\"  "  >> /etc/udev/rules.d/12-dm-permissions.rules
done

cat /etc/udev/rules.d/12-dm-permissions.rules

sleep 3

udevadm control --reload
udevadm trigger

sleep 3

ls -l /dev/mapper/*
ls -l /dev/dm*
