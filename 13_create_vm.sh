#!/usr/bin/env bash
# kickstart 全自动静默安装一个 RAC 节点（OL/RHEL 9、10，版本取自 rac.conf 的 ISO）
#   q35 + SeaBIOS（默认，FIRMWARE=uefi 可切换）；系统盘 virtio(vda)；公网/私网两块网卡（ifname= 按 MAC 固定命名为 PUB_IF/PRIV_IF）；
#   共享盘在安装时就以 shareable virtio-scsi 方式挂上，ks 只使用 vda，不会碰共享盘；
#   %post 中写好 /etc/hosts、Oracle 用户组、预装包、ASM udev 规则。
# 用法: ./13_create_vm.sh <节点名>      例如 ./13_create_vm.sh ol96n1
source "$(dirname "$0")/lib.sh"

[[ $# -eq 1 ]] || die "用法: $0 <节点名>   可选: $(node_names | xargs)"
get_node "$1"
VM=$N_NAME
FQDN=$VM.$DOMAIN

[[ -f $ISO ]] || die "找不到 ISO: $ISO"
vm_exists "$VM" && die "虚拟机 $VM 已存在（如需重装先执行 99_destroy_vms.sh $VM）"
for item in "${SHARED_DISKS[@]}"; do
  [[ -f $SHARED_DIR/${item%%:*}.raw ]] || die "共享盘 ${item%%:*} 不存在，先执行 12_shared_disks.sh"
done

iso_release
PKG=$(preinstall_pkg)
OSV=rhel${ISO_MAJOR}-unknown
for v in ${ISO_SHORT,,}$ISO_VER rhel$ISO_VER; do osinfo-query os short-id="$v" 2>/dev/null | grep -q "$v" && { OSV=$v; break; }; done

# ---------- 生成 kickstart ----------
mkdir -p "$KS_DIR"
KS=$KS_DIR/ks-$VM.cfg
ROOT_HASH=$(openssl passwd -6 "$ROOT_PASSWORD")
ORA_HASH=$(openssl passwd -6 "$ORACLE_PASSWORD")
GRID_HASH=$(openssl passwd -6 "$GRID_PASSWORD")

SSHKEY="sshkey --username=root \"$(cat "$(host_pubkey_file)")\""
FW_LINE="firewall --disabled"; [[ $FIREWALL == enabled ]] && FW_LINE="firewall --enabled --service=ssh"

# ASM udev 规则：按磁盘 serial 前缀匹配（OCR01 -> OCR*），以后新增同前缀的盘无需改规则
PATS=$(for item in "${SHARED_DISKS[@]}"; do n=${item%%:*}; echo "${n%%[0-9]*}*"; done | sort -u | paste -sd'|')
UDEV_RULES=""
for var in ID_SCSI_SERIAL ID_SERIAL_SHORT; do
  UDEV_RULES+="KERNEL==\"sd*\", SUBSYSTEM==\"block\", ENV{DEVTYPE}==\"disk\", ENV{$var}==\"$PATS\", SYMLINK+=\"oracleasm/\$env{$var}\", OWNER=\"$ASM_OWNER\", GROUP=\"$ASM_GROUP\", MODE=\"0660\""$'\n'
done

umask 077
cat > "$KS" <<KSEOF
# ===== ${ISO_SHORT} ${ISO_VER} kickstart: ${VM} (generated $(date '+%F %T')) =====
text
cdrom
eula --agreed
firstboot --disable
reboot

lang ${LANG_}
keyboard --vckeymap=${KEYBOARD} --xlayouts='${KEYBOARD}'
timezone ${TIMEZONE} --utc
timesource --ntp-server=pool.ntp.org

network --device=${PUB_IF} --bootproto=static --ip=${N_PUB} --netmask=255.255.255.0 --gateway=${PUB_GW} --nameserver=${PUB_DNS} --noipv6 --activate --onboot=yes --hostname=${FQDN}
network --device=${PRIV_IF} --bootproto=static --ip=${N_PRIV} --netmask=255.255.255.0 --mtu=9000 --noipv6 --nodefroute --activate --onboot=yes

rootpw --iscrypted --allow-ssh ${ROOT_HASH}
# 安装过程中可 ssh root@<公网IP> 进入安装环境排错（同 root 密码）
sshpw --username=root --iscrypted ${ROOT_HASH}
${SSHKEY}
selinux --${SELINUX}
${FW_LINE}
services --enabled=sshd,chronyd

# 只动系统盘 vda，绝不碰共享盘
ignoredisk --only-use=vda
zerombr
clearpart --all --initlabel --drives=vda
bootloader --location=mbr --boot-drive=vda
reqpart   # 按固件自动建 biosboot 或 /boot/efi
part /boot     --fstype=xfs  --size=1024 --ondisk=vda
part pv.01     --size=1 --grow --ondisk=vda
volgroup ol pv.01
logvol /    --vgname=ol --name=root --fstype=xfs --size=$((ROOT_GB*1024))
logvol swap --vgname=ol --name=swap --size=$((SWAP_GB*1024))
logvol /u01 --vgname=ol --name=u01  --fstype=xfs --size=1 --grow

%packages
@^${OS_ENV:-graphical-server-environment}
bind-utils
chrony
lsof
net-tools
nfs-utils
sysstat
tar
unzip
vim-enhanced
wget
xorg-x11-xauth
-iwl*firmware
%end

%addon com_redhat_kdump --disable
%end

%post --log=/root/ks-post.log
set -x
# ---- /etc/hosts（所有节点一致）----
cat >> /etc/hosts <<'H'
$(hosts_block)
H
echo "NOZEROCONF=yes" >> /etc/sysconfig/network

# ---- Oracle 标准用户组（固定 GID/UID，保证各节点一致）----
if [ "${CREATE_GRID_USER}" = "yes" ]; then
  for g in oinstall:54321 dba:54322 oper:54323 backupdba:54324 dgdba:54325 \\
           kmdba:54326 asmdba:54327 asmoper:54328 asmadmin:54329 racdba:54330; do
    getent group \${g%%:*} >/dev/null || groupadd -g \${g##*:} \${g%%:*}
  done
  id oracle >/dev/null 2>&1 || useradd -u 54321 -g oinstall -G dba,oper,backupdba,dgdba,kmdba,asmdba,racdba oracle
  id grid   >/dev/null 2>&1 || useradd -u 54331 -g oinstall -G dba,asmadmin,asmdba,asmoper,racdba grid
  usermod -p '${ORA_HASH}' oracle
  usermod -p '${GRID_HASH}' grid
  mkdir -p ${GI_BASE} ${GI_HOME} /u01/app/oracle /u01/app/oraInventory
  chown -R grid:oinstall /u01
  chown -R oracle:oinstall /u01/app/oracle
  chmod -R 775 /u01
fi

# ---- 联网安装预装包（失败不影响系统安装）----
if [ -n "${PKG}" ]; then
  timeout 900 dnf -y install ${PKG} || echo "WARN: ${PKG} 安装失败，开机后手工安装"
  [ "${CREATE_GRID_USER}" = "yes" ] && usermod -a -G asmdba,racdba oracle || true
fi

# ---- ASM 共享盘 udev 规则 -> /dev/oracleasm/<serial> ----
cat > /etc/udev/rules.d/99-oracle-asmdevices.rules <<'U'
${UDEV_RULES}U

# ---- 默认启动目标：装了 GUI 就进图形界面 ----
if rpm -q gdm >/dev/null 2>&1; then systemctl set-default graphical.target; else systemctl set-default multi-user.target; fi

# ---- RAC 常规设置 ----
systemctl disable avahi-daemon 2>/dev/null || true
grubby --update-kernel=ALL --args="transparent_hugepage=never"
%end
KSEOF
umask 022
log "kickstart: $KS"

# ---------- 共享盘参数 ----------
SHARED_ARGS=()
for item in "${SHARED_DISKS[@]}"; do
  name=${item%%:*}
  SHARED_ARGS+=(--disk "path=$SHARED_DIR/$name.raw,format=raw,bus=scsi,cache=none,io=native,shareable=on,serial=$name")
done

# ---------- 固件 ----------
# 注意：本机 edk2-ovmf 202608 下 OL9 安装后的系统卡在 GRUB 之后（安装程序本身正常），所以默认用 BIOS
BOOT_ARGS=()
[[ ${FIRMWARE:-bios} == uefi ]] && BOOT_ARGS=(--boot uefi)

# ---------- 安装 ----------
mkdir -p "$LOG_DIR"
log "开始安装 $VM (os-variant=$OSV)，串口日志: $LOG_DIR/console-$VM.log"
virt-install \
  --name "$VM" \
  --memory "$VM_MEM" \
  --vcpus "$VM_CPUS" \
  --cpu host-passthrough \
  --machine q35 \
  "${BOOT_ARGS[@]}" \
  --os-variant "$OSV" \
  --location "$ISO" \
  --initrd-inject "$KS" \
  --extra-args "inst.ks=file:/$(basename "$KS") inst.text inst.sshd ifname=${PUB_IF}:${N_PUBMAC} ifname=${PRIV_IF}:${N_PRIVMAC} console=tty0 console=ttyS0,115200n8" \
  --disk "path=$IMG_DIR/$VM-os.qcow2,size=$OS_DISK_GB,format=qcow2,bus=virtio,cache=none,io=native,discard=unmap" \
  --controller type=scsi,model=virtio-scsi \
  "${SHARED_ARGS[@]}" \
  --network "network=$PUB_NET,model=virtio,mac=$N_PUBMAC" \
  --network "network=$PRIV_NET,model=virtio,mac=$N_PRIVMAC" \
  --graphics spice --video virtio \
  --serial "pty,log.file=$LOG_DIR/console-$VM.log" \
  --noautoconsole \
  --wait -1

log "$VM 安装完成。ssh root@$N_PUB   （虚拟机内日志: /root/ks-post.log）"
