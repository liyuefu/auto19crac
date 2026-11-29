#!/bin/bash
#change format from dos to unix
#2023.06.19 useradd 增加oracle, grid时,在-G后面也要加oinstall. 否则/etc/group没有. 执行orachk时报错没有权限访问密码文件. Databases alert log showing ORA-17503/ORA-01017 (Doc ID 2919585.1)
cd /stage
command -v dos2unix >/dev/null && dos2unix *.sh *.ini rac.conf
. /stage/rac.conf

check_system_security() {
    # 检查 SSH 是否允许 root 登录
    # OL9 的设置可能在 /etc/ssh/sshd_config.d/ 下，用 sshd -T 取生效值
    if ! sshd -T 2>/dev/null | grep -qi '^permitrootlogin yes'; then
        echo "-----------------------------------------------------------------"
        echo -e "${ERROR}`date +%F' '%T`: please check :"
        echo "1️⃣ /etc/ssh/sshd_config 中是否存在 PermitRootLogin yes"
        echo "   → 建议设置为 PermitRootLogin yes，允许 root 远程登录"
        echo "----------------------------------------"
        return 1
    fi

    # 检查 root 用户的 umask 是否为 022
    root_umask=$(umask)
    if [ "$root_umask" != "0022" ] && [ "$root_umask" != "022" ]; then
        echo "-----------------------------------------------------------------"
        echo -e "${ERROR}`date +%F' '%T`: please check :"
        echo "2️⃣ root 用户的默认 umask 是否为 022"
        echo "   → 可通过 sudo -i umask 查看，建议设置为 022"
        echo "----------------------------------------"
        return 1
    fi

    # 检查 swap 是否大于 4G
    swap_total=$(free -m | awk '/Swap:/ {print $2}')
    if [ "$swap_total" -lt 4000 ]; then
        echo "-----------------------------------------------------------------"
        echo -e "${ERROR}`date +%F' '%T`: please check :"
        echo "3️⃣ 系统 swap 空间是否大于 4G"
        echo "   → 可通过 free -g 查看，建议至少配置 4G swap"
        echo "----------------------------------------"
        return 1
    fi

    # 所有检查通过
    return 0
}
check_system_security
if [ $? -ne 0 ]; then
    echo "-----------------------------------------------------------------"
    echo "   check failed. exit now."
    echo "----------------------------------------"
    exit 1
else
    echo "✅ 安全配置检查通过..."
fi


# setup host01
#check hostname setup on rac.conf
if [ "$(hostname -s)" = "${NODE1_HOSTNAME}" ]; then
  export  ORA_SID=${DB_NAME}1
  export GI_SID=+ASM1
elif [ "$(hostname -s)" = "${NODE2_HOSTNAME}" ]; then
  export  ORA_SID=${DB_NAME}2
  export GI_SID=+ASM2
else
  echo "check rac.conf (NODES), make sure NODE1_HOSTNAME/NODE2_HOSTNAME match current host: $(hostname -s). exit now."
  exit 1
fi


####install RPM package. support RHEL7/8/9/10 ########################
OSVER=`sed -n 's/^VERSION_ID="\{0,1\}\([0-9]*\).*/\1/p' /etc/os-release`
if [ "$OSVER" != 7 ] && [ "$OSVER" != 8 ] && [ "$OSVER" != 9 ] && [ "$OSVER" != 10 ] ; then
    echo "Only support RHEL/OL 7/8/9/10. Exit"
    exit 1;
fi
# RHEL/OL 10 只支持 19.32 及以上（Oracle 19c Release Notes: Installing Oracle Database 19c on OL10 and RHEL10）
if [ "$OSVER" = 10 ] && [ "${GI_RU:-}" != 39467003 ]; then
    echo -e "${INFO}RHEL/OL 10 需要 19.32 RU (GI_RU=39467003) 或更新的 RU，当前 GI_RU=${GI_RU:-}，请确认 rac.conf 的补丁"
fi


ISO_MOUNT_DIR="/mnt"
# rac.conf 的 ISO 是宿主机路径：20 prep 已把它插进节点光驱，这里挂 /dev/sr0；
# 若 /stage 下有同名 iso（手工复制的）则 loop 挂载
if [ "`ls -A $ISO_MOUNT_DIR`" = "" ]; then
  if [ -n "${ISO:-}" ] && [ -f "/stage/$(basename "$ISO")" ]; then
    mount -o loop "/stage/$(basename "$ISO")" $ISO_MOUNT_DIR
  else
    mount /dev/sr0 $ISO_MOUNT_DIR
  fi
  if [ $? != "0" ]; then
    echo "please mount ISO on /mnt."
    exit 1
  fi
fi

if [ ! -d /etc/yum.repos.d/bak ]; then
  mkdir /etc/yum.repos.d/bak
fi
find /etc/yum.repos.d -maxdepth 1 -name '*.repo' -exec mv -t /etc/yum.repos.d/bak {} +


#create iso.repo file
if [ "$OSVER" != "7" ]; then
#for RHEL8/RHEL9/RHEL10
cat > /etc/yum.repos.d/iso.repo <<EOF
[iso_appstream]
name=iso_appstream
baseurl=file:///mnt/AppStream
enabled=1
gpgcheck=0
[iso_baseos_base]
name=iso_baseos_base
baseurl=file:///mnt/BaseOS
enabled=1
gpgcheck=0
EOF
else
cat > /etc/yum.repos.d/iso.repo <<EOF
[iso]
name=iso
baseurl=file:///mnt
enabled=1
gpgcheck=0
EOF
fi    


#RPM package 
if [ "$OSVER" = "7" ]; then
cat  > /stage/pkg.lst <<EOF
compat-libstdc++-33
binutils
compat-libcap1
gcc
gcc-c++
glibc
glibc-devel
ksh
libaio
libaio-devel
libgcc
libstdc++
libstdc++-devel
libXi
libXtst
make
sysstat
xdpyinfo
psmisc
expect
xorg-x11-xauth
EOF
elif [ "$OSVER" = "8" ]; then
cat  > /stage/pkg.lst <<EOF
bc
binutils
elfutils-libelf
elfutils-libelf-devel
fontconfig-devel
gcc
glibc
glibc-devel
ksh
libaio
libaio-devel
libXrender
libX11
libXau
libXi
libXtst
libgcc
libnsl
librdmacm
libstdc++
libstdc++-devel
libxcb
libibverbs
make
smartmontools
expect
sysstat
EOF
elif [ "$OSVER" = "9" ]; then
cat  > /stage/pkg.lst <<EOF
bc
binutils
compat-openssl11
elfutils-libelf
fontconfig
gcc
glibc
glibc-devel
ksh
libaio
libaio-devel
libasan
liblsan
libX11
libXau
libXi
libXrender
libXtst
libxcrypt-compat
libgcc
libibverbs
libnsl
librdmacm
libstdc++
libstdc++-devel
libxcb
libvirt-libs
make
policycoreutils
policycoreutils-python-utils
smartmontools
sysstat
expect
EOF
elif [ "$OSVER" = "10" ]; then
#同 RHEL9 列表，去掉 EL10 已移除的 compat-openssl11
cat  > /stage/pkg.lst <<EOF
bc
binutils
elfutils-libelf
fontconfig
gcc
glibc
glibc-devel
ksh
libaio
libaio-devel
libasan
liblsan
libX11
libXau
libXi
libXrender
libXtst
libxcrypt-compat
libgcc
libibverbs
libnsl
librdmacm
libstdc++
libstdc++-devel
libxcb
libvirt-libs
make
policycoreutils
policycoreutils-python-utils
smartmontools
sysstat
expect
openssl
EOF
fi

yum install -y `awk '{print $1}' /stage/pkg.lst`
if [ $? -ne 0 ]; then
    echo "check yum and iso."
    exit 1
fi
#for RHEL8/9/10 need libcap1 , but not on ISO, so install from local disk.
if [ "$OSVER" != "7" ]; then
  yum install -y /stage/compat-libcap1*.rpm
fi


rpm -ivh /stage/compat-libstdc++-33-3.2.3-72.el7.x86_64.rpm
#CVUQDISK_GRP=oinstall; export CVUQDISK_GRP
#rpm -iv cvuqdisk-1.0.10-1.rpm


###########################just for RHEL7###############
#mount /dev/sr0 /mnt
#cat > /etc/yum.repos.d/redhat.repo <<EOF
#[iso]
#name=iso
#baseurl=file:///mnt
#enabled=1
#gpgcheck=0
#EOF

##pkg. ref: Doc ID 1587357.1
#cat > /stage/pkg.lst <<EOF
#bc
#binutils
#compat-libcap1
#compat-libstdc++33
#elfutils-libelf
#elfutils-libelf-devel
#fontconfig-devel
#glibc
#glibc-devel
#ksh
#libaio
#libaio-devel
#libX11
#libXau
#libXi
#libXtst
#libXrender
#libXrender-devel
#libgcc
#libstdc++
#libstdc++-devel
#libxcb
#make
#net-tools
#smartmontools
#sysstat
#xorg-x11-xauth
#nfs-utils
#psmisc
#expect
#EOF
#
#yum install -y `awk '{print $1}' /stage/pkg.lst`
#rpm -ivh compat-libstdc++-33-3.2.3-72.el7.x86_64.rpm
#CVUQDISK_GRP=oinstall; export CVUQDISK_GRP
#rpm -iv cvuqdisk-1.0.10-1.rpm
#
############################just for RHEL7 end#####################
cat > /etc/profile.d/oracle-grid.sh <<EOF
#Setting the appropriate ulimits for oracle and grid user
if [ \$USER = "oracle" ]; then
  if [ \$SHELL = "/bin/ksh" ]; then
    ulimit -u 16384
    ulimit -n 65536
  else
    ulimit -u 16384 -n 65536
  fi
fi
if [ \$USER = "grid" ]; then
  if [ \$SHELL = "/bin/ksh" ]; then
    ulimit -u 16384
    ulimit -n 65536
  else
    ulimit -u 16384 -n 65536
  fi
fi
EOF

cat > /etc/security/limits.d/99-grid-oracle-limits.conf <<EOF
oracle soft nproc 16384
oracle hard nproc 16384
oracle soft nofile 65536
oracle hard nofile 65536
oracle soft stack 10240
oracle hard stack 32768
oracle soft memlock -1
oracle hard memlock -1
grid soft nproc 16384
grid hard nproc 16384
grid soft nofile 65536
grid hard nofile 65536
grid soft stack 10240
grid hard stack 32768
grid soft memlock -1
grid hard memlock -1
EOF

# Recommended value for NOZEROCONF
cat  >> /etc/sysconfig/network <<EOF
NOZEROCONF=yes
EOF



#disable transparent_hugepage
mv /etc/default/grub /etc/default/grub.def
sed 's/\(.*\)quiet/\1quiet transparent_hugepage=never numa=off/' /etc/default/grub.def > /etc/default/grub
grub2-mkconfig -o /boot/grub2/grub.cfg
[ -d /boot/efi/EFI/redhat ] && grub2-mkconfig -o /boot/efi/EFI/redhat/grub.cfg
grubby --update-kernel=ALL --args="transparent_hugepage=never numa=off"
###

cat > /etc/hosts <<EOF
127.0.0.1   localhost localhost.localdomain localhost4 localhost4.localdomain4
::1         localhost localhost.localdomain localhost6 localhost6.localdomain6
EOF

cat >> /etc/hosts <<EOF
# Public host info
${NODE1_PUBLIC_IP}    ${DOMAIN_NAME:+${NODE1_HOSTNAME}.${DOMAIN_NAME} }${NODE1_HOSTNAME}
${NODE2_PUBLIC_IP}    ${DOMAIN_NAME:+${NODE2_HOSTNAME}.${DOMAIN_NAME} }${NODE2_HOSTNAME}
# Private host info
${NODE1_PRIV_IP}     ${NODE1_PRIVNAME}
${NODE2_PRIV_IP}     ${NODE2_PRIVNAME}
# Virtual host info
${NODE1_VIP_IP}      ${DOMAIN_NAME:+${NODE1_VIPNAME}.${DOMAIN_NAME} }${NODE1_VIPNAME}
${NODE2_VIP_IP}      ${DOMAIN_NAME:+${NODE2_VIPNAME}.${DOMAIN_NAME} }${NODE2_VIPNAME}
EOF

# SCAN_IP1（rac.conf 的 SCAN_IP）非空：单 SCAN IP 写入 hosts；为空表示 SCAN 由 DNS 解析
if [ -n "${SCAN_IP1:-}" ]; then
echo "-----------------------------------------------------------------"
echo -e "${INFO}`date +%F' '%T`: Setup SCAN on /etc/hosts"
echo "-----------------------------------------------------------------"
cat >> /etc/hosts <<EOF
# SCAN
${SCAN_IP1}      ${DOMAIN_NAME:+${SCAN_NAME}.${DOMAIN_NAME} }${SCAN_NAME}
EOF
else
  echo -e "${INFO}SCAN ${SCAN_NAME} by DNS: $(getent ahostsv4 ${SCAN_NAME} | awk '{print $1}' | sort -u | xargs)"
fi



#####

#add kernel params. ref: (Doc ID 1587357.1)
#cat > /etc/sysctl.d/97-oracledatabase-sysctl.conf <<EOF
#fs.aio-max-nr = 1048576
#fs.file-max = 6815744
#kernel.shmall = 18446744073692774399
#kernel.shmmax = 18446744073692774399
#kernel.shmmni = 4096
#kernel.sem = 250 32000 100 128
#kernel.panic_on_oops = 1
#net.ipv4.ip_local_port_range = 9000 65500
#net.core.rmem_default = 262144
#net.core.rmem_max = 4194304
#net.core.wmem_default = 262144
#net.core.wmem_max = 1048576
#EOF
#add kernel params. ref: (Doc ID 1587357.1)
#2025.09.04  ref: 1286796.1
#net.ipv4.conf.$NET_DEVICE_PUBLIC.rp_filter = 1
#net.ipv4.conf.$NET_DEVICE_PRIVATE.rp_filter = 2

cat > /etc/sysctl.d/97-oracledatabase-sysctl.conf <<EOF
kernel.sem = 250 32000 100 128
# ref: Orabug: 26798697
kernel.panic_on_oops = 1
#turn off ASLR
kernel.exec-shield=0
kernel.randomize_va_space=0
fs.file-max = 6815744
kernel.shmall = 18446744073692774399
kernel.shmmax = 18446744073692774399
kernel.shmmni = 4096
fs.aio-max-nr = 1048576

net.core.rmem_default = 262144
net.core.rmem_max = 4194304
net.core.wmem_default = 262144
net.core.wmem_max = 1048576
net.ipv4.ip_local_port_range = 9000 65500
#vm.min_free_kbytes = 1048576 #when RAM >=256G, set it.
#vm.swappiness = 10
kernel.numa_balancing = 0
net.ipv4.conf.$NET_DEVICE_PUBLIC.rp_filter = 1
net.ipv4.conf.$NET_DEVICE_PRIVATE.rp_filter = 2
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.ipfrag_low_thresh= 15728640
net.ipv4.ipfrag_high_thresh= 16777216
EOF

/sbin/sysctl --system

userdel -fr oracle 2>/dev/null
userdel -fr grid 2>/dev/null
groupdel oinstall 2>/dev/null
groupdel dba 2>/dev/null
groupdel backupdba 2>/dev/null
groupdel dgdba 2>/dev/null
groupdel kmdba 2>/dev/null
groupdel racdba 2>/dev/null
groupdel oper 2>/dev/null
groupdel asmadmin 2>/dev/null
groupdel asmoper 2>/dev/null
groupdel asmdba 2>/dev/null

groupadd -g 1001 oinstall
groupadd -g 1002 oper
groupadd -g 1003 dba
groupadd -g 1004 asmadmin
groupadd -g 1005 asmoper
groupadd -g 1006 asmdba
groupadd -g 1007 backupdba
groupadd -g 1008 dgdba
groupadd -g 1009 kmdba
groupadd -g 1010 racdba
# 不用 openssl passwd：EL10 最小安装没有 openssl 命令，-p 会拿到空值导致 useradd 失败
useradd oracle -m -u 54321 -g 1001 -G 1001,1002,1003,1004,1006,1007,1008,1009,1010 || { echo "useradd oracle failed"; exit 1; }
useradd grid   -m -u 54331 -g 1001 -G 1001,1002,1003,1004,1005,1006 || { echo "useradd grid failed"; exit 1; }
printf '%s\n' "oracle:${ORACLE_PASSWORD}" "grid:${GRID_PASSWORD}" | chpasswd || { echo "chpasswd failed"; exit 1; }

#export ORACLE_BASE=/u01/app/grid
#export ORACLE_HOME=/u01/app/19.0.0/grid
#export ORACLE_SID=${GI_SID}
#export PATH=\$PATH:\$ORACLE_HOME/bin
cat >> /home/grid/.bash_profile <<EOF
export ORACLE_BASE=$GI_BASE
export ORACLE_HOME=$GI_HOME
export ORACLE_SID=${GI_SID}
export PATH=\$PATH:\$ORACLE_HOME/bin

umask 022
EOF

#export ORACLE_BASE=/u01/app/oracle
#export ORACLE_HOME=\$ORACLE_BASE/product/19.0.0/dbhome_1
#export ORACLE_SID=${ORA_SID}
#export PATH=\$PATH:\$ORACLE_HOME/bin:
cat >> /home/oracle/.bash_profile <<EOF
export ORACLE_BASE=$DB_BASE
export ORACLE_HOME=$DB_HOME
export ORACLE_SID=${ORA_SID}
export PATH=\$PATH:\$ORACLE_HOME/bin:
umask 022
EOF


cat >> /etc/pam.d/login <<EOF
session    required     pam_limits.so
EOF
#disable selinux
sed -i "s#SELINUX=enforcing#SELINUX=disabled#g" /etc/selinux/config
setenforce 0

#set tmpfs 2G
#cat >>/etc/fstab <<EOF
#tmpfs           /dev/shm        tmpfs   defaults,size=2g        0 0
#EOF
# /dev/shm 默认是内存的一半；ASM 默认 MEMORY_TARGET 约 2G，小内存机器会 ORA-00845。
# rac.conf 设置 SHM_SIZE（如 3g）时调大 /dev/shm
if [ -n "${SHM_SIZE:-}" ]; then
  sed -i '/[[:space:]]\/dev\/shm[[:space:]]/d' /etc/fstab
  echo "tmpfs           /dev/shm        tmpfs   defaults,size=${SHM_SIZE}        0 0" >> /etc/fstab
  mount -o remount,size=${SHM_SIZE} /dev/shm
  df -h /dev/shm
fi


#time
systemctl stop chronyd
systemctl disable chronyd
if [ -f /etc/chrony.conf ]; then
  mv /etc/chrony.conf /etc/chrony.conf.bak
fi
#firewall
systemctl stop firewalld
systemctl disable firewalld
#tuned
systemctl stop tuned.service
systemctl disable tuned.service

#
systemctl stop avahi-dnsconfd
systemctl stop avahi-daemon
systemctl disable avahi-dnsconfd
systemctl disable avahi-daemon

#ref: 2380526.1
#for RHEL8, if stop NetworkManager, netcar can not be turned on.
if [ "$OSVER" = 7 ]; then
  systemctl stop NetworkManager.service
  systemctl disable NetworkManager.service
fi


#for dbca . ref: Doc ID 2331884.1 
cat  >> /etc/systemd/system.conf <<EOF
DefaultTasksMax=infinity 
EOF

# 用户/组 GID 重建后，让 udev 按新的 grid:asmadmin 重新设置共享盘属主
systemctl restart systemd-udevd   # udevd 缓存了旧的组 ID，必须重启才能识别新的 asmadmin
udevadm control --reload-rules
udevadm trigger --type=devices --action=change
sleep 2
ls -lL ${DISKDISCOVERYSTRING} 2>/dev/null
