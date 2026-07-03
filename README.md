# 概念
GI_MRP 是每月发布的GI的补丁，RAC打GI_MRP， 单实例（含ASM）打DB_MRP
DB_MRP是每月发布的DB的补丁。
# 使用步骤
虚拟机需要执行如下步骤1,2,3, 生产环境从步骤4开始。
1. *修改config。ini文件。比如ISO文件，software目录，数据库名
2. *执行change.sh.  根据config。ini修改setup.ini文件,redhat1.ini/redhat2.ini
3. *执行01 建立2个虚拟机， 然后执行01a 把共享盘加到虚拟机上。

4. 把所有软件包和补丁(db, grid, gi_RU, gi_mrp, db_mrp(如果没有gi_mrp), dpmp,opatch)，以及这个auto脚本都复制到虚拟机1,/stage目录。虚拟机2只复制这个auto脚本，不需要oracle安装包和补丁。
5. 修改setup.ini文件。比如密码，内存 Totalmemory, redo size, IP地址等 在先在节点1执行03，然后在节点2执行03, 这样依次执行03,04,05脚本。
sys密码必须以字母开头不能是数字和特殊字符。

export SYS_PASSWORD=Welcome1_
export PDB_PASSWORD=Welcome1_
export GRID_PASSWORD=!qaz@wsx
export ORACLE_PASSWORD=!qaz@wsx
export ROOT_PASSWORD=!qaz@wsx

#共享盘位置，需要3个ocr盘。
export OCR_REDUNDANCY=NORMAL
export OCR_DISK=/dev/oracleasm/asm*ocr*
export DATA_DISK=/dev/oracleasm/asm*data*
export ARCH_DISK=/dev/oracleasm/asm*arch*
export DISKDISCOVERYSTRING=/dev/oracleasm/asm*
#网络部分根据实际调整。
2个节点的网卡名字必须一样。 私网网卡目前不支持配置多个私网网卡。

#建库参数,比如字符集。 totalmemory是分给oracle使用的内存，比如256G,准备给oracle使用全部的，就写256G,如果只给oracle使用128G,其他给tomcat使用，就写128G
#如果写过大，建实例失败。如果不确定，可以写小一点，建库后调整。
export CHARACTERSET=ZHS16GBK
#total memory, MB
export TOTALMEMORY=6140
# redo log file size MB
export REDOLOGFILESIZE=1024
# FRA size, MB
export FRASIZE=20480




6. 在节点1上执行06,07,08,09脚本.06-before-gi-install-check.sh 用于安装grid前检查。 
# 概述

这个readme测试过对19.17,19.19,19.24,19.27的安装.
ref: 
    Applying a 12c GI PSU With opatchauto in GI Cluster or Standalone Environment (Doc ID 1594183.1)
    Document 1587357.1.pdf

    grid-infrastructure-installation-and-upgrade-guide-linux.pdfRequirements for Installing Oracle Database 19c on OL7 or RHEL7 64-bit (x86-64) (Doc ID 2551169.1)

    Requirements for Installing Oracle Database 19c on OL7 or RHEL7 64-bit (x86-64) (Doc ID 2551169.1)

    https://oracle-base.com/articles/19c/oracle-db-19c-installation-on-oracle-linux-8#patch-installation  (先打补丁再建库)

    Document 2551169.1.pdf
    How to Apply a Grid Infrastructure Patch Before Grid Infrastructure Configuration (before root.sh or rootupgrade.sh or gridsetup.bat) is Executed (Doc ID 1410202.1)



# create: 2021.07.06

# update:2021.07.09
为提高打补丁速度，redo设置为300M
${DB_HOME}/bin/dbca -silent -createDatabase
。。。
  -redoLogFileSize 300 \\

# update: 2022.04.20
sed change selinux, CANNOT use /etc/sysconfig/selinux, must use original file /etc/selinux/config

# update: 2022.11.25
 ref:Requirements for Installing Oracle Database 19c on OL7 or RHEL7 64-bit (x86-64) (Doc ID 2551169.1) 
 内核参数  panic_on_oops  1, 在/etc/sysctl.d/98-oraclekernel.conf

# update: 2022.11.27
19.11和19.17用autopatch打补丁不同. 19.11不需要指定oh,可以gi ,db一起打.  19.17. 不指定oh时, db没有打.所以分开打.分别在06-gi_install.sh, 07-db_install.sh 用applyRU打.
08建磁盘组改用asmca, 磁盘组信息在配置文件.

ref:Doc ID 1594183.1,可能是因为没有建库。所以没有打补丁
 If no database is registered in OCR for a RAC home, the home will not be patched.

# update: 2023.05.04 
fix 建/etc/profile.d/oracle-grid.sh, $USER,$SHELL前加转义符\
# update: 2023.05.12. 
优化输出,调整安装文档步骤说明. 安装gi,db时,分别已经applyRU了,所以不需要单独打patch. 节省时间.
把文档放到doc下.

# update: 2023.05.25
 测试用一样的脚本安装19.19. 安装成功.
目前这个脚本测试过19.17, 19.19.
需要在setup.ini指定DB_RU的补丁号即可.
#update: 2024.02.17
ORA_SID 从setup.ini 读取DB_NAME, 修复了写死的orcl


# update: 2024.02.23 
从2023.2月开始, MRP分DBMRP和GIMRP.分别用于单实例和RAC.
RAC使用的RU是GI_RU,所以把setup.ini的DB_RU修改为GI_RU,以避免误解.

# update: 2024.02.25
How to Apply a Grid Infrastructure Patch Before Grid Infrastructure Configuration (before root.sh or rootupgrade.sh or gridsetup.bat) is Executed (Doc ID 1410202.1)
如何安装GI MRP,  可以使用
To apply Release Updates and Non-RU patches in one command:

$GI_HOME/gridSetup.sh -applyRU <downloaded patch location> -applyOneOffs <downloaded Patch location>

gi 安装,加上GI_MRP, 
db 安装,加上GI_MRP, DB_DPBP

# update: 2024.02.26
 remove datapatch after dbca create db with customize (not general purpose or data wharehouse)
ref: https://mikedietrichde.com/2017/05/25/dbca-execute-datapatch-oracle-database-12-2/

# update: 2024.02.27
RHEL8, RHEL9 的NetworkManager如果去掉,网卡不能自动启动. 所以RHEL8/9在03脚本中,不禁用NetworkManager.

# update: 2024.02.27
OL9 kickstart 不支持virtualbox 6版本. https://forums.virtualbox.org/viewtopic.php?t=109597
需要升级到virtualbox 7.0.14
# update: 2024.02.28.
1) 在openssh 8.x (OL9.2) 配ssh 改变.ref:INS-06006 GI RunInstaller Fails If OpenSSH Is Upgraded to 8.x (Doc ID 2555697.1)
 ref: https://blog.csdn.net/yhw1809/article/details/132968293?spm=1001.2014.3001.5502
 除了加-T,还需要加-O. scp 修改为:
 # Rename the original scp.
mv /usr/bin/scp /usr/bin/scp.orig
# Create a new file </usr/bin/scp>.
vi /usr/bin/scp
# Add the below line to the new created file </usr/bin/scp>.
/usr/bin/scp.orig -T -O $*
# Change the file permission.
chmod 555 /usr/bin/scp
# Begin operation（sush as installation, opatch(auto), CVU and so on）
# After operation
mv /usr/bin/scp.orig /usr/bin/scp

# upddate: 2025.05.01 
改为使用定制数据库，不选择所有oiption.比如jvs等组件。

2)同时,需要修改sshUserSetup.sh 文件, 把BITS=1024修改为BITS=3072
   cat >/stage/fix_sshUserSetup.sh <<EOF source /stage/setup.ini
      cd $GI_HOME/deinstall;
      sed -i.bak 's/BITS=1024/BITS=3072/g' sshUserSetup.sh
EOF
sh /stage/fix_sshUserSetup.sh


3) dbca建库前也要设置 CV_ASSUME_DISTID
否则报错: WARNING] [INS-06005] Unable to get SSH connectivity details 
否则cluvfy 检查连接失败
Verification cannot proceed cluvfy


# 2024.02.29 
OL9/RHEL9
------------must apply-----------
p35037840_190000_Linux-x86-64.zip GIRU19.19 
p35869815_1919000DBRU_Linux-x86-64.zip  GI_MRP_19.19.0.0.231017
p35261302_1919000DBRU_Generic.zip : DPBP
p35775632_190000_Linux-x86-64.zip : stubs.tar (for RHEL9/OL9 only, MUST apply)
p6880880_190000_Linux-x86-64.zip: opatch 12.2.0.1.37

----------------optional-----------
p35471995_1919000DBRU_Linux-x86-64.zip:  2023.Mar RU issue 1.32.(optional)
p35986911_1919000DBRU_Linux-x86-64.zip:   2023.Mar RU issue 1.31. (optional)     
p35859251_1919000DBRU_Linux-x86-64.zip: Merge patch(for RHEL7/OL9 only, optional)

# 2024.02.29
检查dbca建库时使用了
  -templateName General_Purpose.dbc \\
所以,需要执行datapatch. 

# 2024.09.13
GI_MRP在06脚本使用变量。
修改为可以在linux建虚拟机。
打补丁： GI_RU, GI_RMP, DB_DPBP


# 2024.10.13
GI 的oneoff patch 可以在setup设置。 19.23需要比19.19更新的opatch
不需要DB的MRP，因为RAC使用GI 的MRP。 DB MRP是给单实例数据库的。 参考MRP的FAQ
使用chnage.sh 从model创建建vm的脚本和setup.ini,使用不同的RHEL版本时，需要修改config.ini的RHEL_VER参数
redhat 8.6 不要用rhel8.6 安装RAC。ref： INSTANCE CRASHES FREQUENTLY WITH "IPC SEND TIMEOUT" ERROR (Doc ID 3002418.1)
对于RHEL9, 需要安装 p35775632_190000_Linux-x86-64.zip

# 2024.10.14 
修改change.sh从ISO文件名判断RHEL的版本，决定使用哪个redhat.ini文件。
doc: Requirements for Installing Oracle Database/Client 19c (19.22 or higher) on OL9 or RHEL9 64-bit (x86-64) (Doc ID 2982833.1)

# 2025.03.27
发现一个小bug.limits.conf的配置和/etc/profile.d/oracle-grid.sh的值不匹配。
后者优先级更高，实际设置nproc, nofiles

# 2025.05.29
建虚拟机文件目录加上-p
virtualbox升级到7.1.8后，在用unattend建虚拟机时需要设置用户名和密码
VBoxManage unattended install "$var_nodename2" --iso "$var_iso" --package-selection-adjustment "minimal" --script-template="redhat2.ini" --time-zone="Australia/Sydney" --user="vboxuser" --user-password="Welcome1"

# 2025.05.31
当没有GI_MRP时，可能有DB_MRP,这时执行07脚本安装数据库软件时，也不能使用DB_MRP,因为这不是给RAC使用的。 参看：    
Starting in February 2023, MRPs are delivered separately for Single Instance DB (SIDB) installs and RAC installs. The 19c DB MRPs, which include DB/ASM fixes cumulatively, are to be applied to SIDB installs. Whereas, the 19c GI MRPs (system patches), which include DB and OCW/ACFS/ASM fixes cumulatively, are to be applied to RAC installs that have DB and GI homes.

Introducing Monthly Recommended Patches (MRPs) and FAQ (Doc ID 2898740.1)
fix: 05脚本也要在其他节点执行，建立/u01等目录

# 2025.08.20
05步骤在每个节点执行。名字上写明。
unzip 时详细写zip文件名，比如补丁前加p,而不是*
# 2025.08.27
fix: 使用GRID_BASE,GI_HOME, DB_BASE,DB_HOME在03,05脚本中，原来是写死了。
# 2025.08.28
fix: scp bug,ref 2555697.1. RHEL8.6 scp bug (OPTION="-T \$*"). add parameter for db(totalmemory, redo size, fra size).
# 2025.09.04
fix: rf_filter,改用网卡名，原来写死bond0,bond1. 把NET_DEVICE1改为NET_DEVICE_PUBLIC, NET_DEVICE2改为NET_DEVICE_PRIVATE
# 2025.09.16
经过确认此文档， 脚本05增加了 chmod -R 775 /u01
https://docs.oracle.com/en/database/oracle/oracle-database/19/cwlin/about-creating-oracle-base-oracle-home-directories.html
#2025.09.22.
修复了09.16 的chown -R 755 /u01的错误。修复了检查时报错信息确定位置。
确认了OJVM不安装在GRID_HOME,所以gi-install脚本不加入OJVM. 而db-install要加入。ref: https://mikedietrichde.com/2020/01/24/do-you-need-to-apply-ojvm-patches-to-grid-infrastructure/, Doc ID 1929745.1
修复了创建oracle，grid用户时， 使用setup.ini的ORACLE_PASSWORD, GIRD_PASSWORD参数。
# 2025.09.22
补充了readme.密码要求等
# 2026.05.31
增加GI_ONEOFF,DB_ONEOFF
# 2026.06.10
fix DB_ONEOFF bug
# 2026.06.27
fix unzip ONEOFF, with su grid -c "" so the patch owner is grid.
06脚本去掉检查gi_installation.sh的结果。
# 2026.06.28
fix 05脚本 DB_ONEOFF bug, 加入DB_ONEOFF用oracle解压
fix 05 chown grid:oinstall /stage /stage/*, chmod -R 775 /stage/patch, oracle可以解压补丁到这个目录
