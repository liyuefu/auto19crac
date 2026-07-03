#!/bin/bash

# 将 /usr/bin/virtualbox 添加到系统 PATH 中
export PATH="/usr/bin/virtualbox:$PATH"

# 定义变量
var_nodename1="1929c1"
var_nodename2="1929c2"
var_groupname="test-1929rac"
var_vmdata="/home/nome/work/vm"
var_iso="/home/nome/software/linuxiso/rhel-8.10-x86_64-dvd.iso"

# 创建共享磁盘
VBoxManage createmedium disk --filename "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr01.vdi" --size 2048 --format VDI --variant Fixed
VBoxManage createmedium disk --filename "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr02.vdi" --size 2048 --format VDI --variant Fixed
VBoxManage createmedium disk --filename "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr03.vdi" --size 2048 --format VDI --variant Fixed
VBoxManage createmedium disk --filename "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data01.vdi" --size 10240 --format VDI --variant Fixed
VBoxManage createmedium disk --filename "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data02.vdi" --size 10240 --format VDI --variant Fixed

