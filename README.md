# auto19ckvmrac：KVM 双节点 Oracle 19c RAC 一键安装

宿主机（Manjaro + libvirt）上建两台 Oracle Linux 9.6 虚拟机，静默安装 19c RAC
（19.28 RU + GI MRP + DPBP + one-off），所有脚本、配置、安装介质都在本目录。
也支持 OL/RHEL 10（19.32 RU，见下文「OL/RHEL 10」）。

```bash
./00_install_all.sh           # 一键全流程：建虚拟机 + 装 RAC，约 2.5 小时
# 或分两段：
./10_install_vms.sh           # 1. 建两个节点（约 10 分钟，PARALLEL=1 并行）
./20_install_rac.sh           # 2. 装 GI + DB + 建库（约 2 小时）
./20_install_rac.sh status    # 查看集群和数据库状态
```

## 文件与编号

编号即执行顺序：`0x` 一键，`1x` 建虚拟机（宿主机），`2x` 装 RAC，`9x` 清理/删除。

| 文件 | 在哪执行 | 作用 |
|---|---|---|
| `00_install_all.sh` | 宿主机 | 一键：10 → 20 |
| `10_install_vms.sh` | 宿主机 | 一键建虚拟机：11 → 12 → 每个节点 13 → 14（已存在的节点跳过）；`PARALLEL=1` 并行 |
| `11_host_prep.sh` | 宿主机 | libvirt、私网 `${ENV_NAME}-priv`(MTU 9000)、存储池、dnsmasq 登记节点/VIP 的 DNS、节点/VIP/SCAN 的 DHCP 保留 |
| `12_shared_disks.sh` | 宿主机 | 创建共享盘（raw 预分配），给已存在的节点补挂 |
| `13_create_vm.sh <节点>` | 宿主机 | 生成 kickstart，virt-install 静默装一个节点 |
| `14_check_vms.sh [节点]` | 宿主机 | 检查公网/私网互通（MTU 9000）、SCAN 解析、`/dev/oracleasm`、预装包、THP |
| `20_install_rac.sh [步骤]` | 宿主机 | 一键装 RAC：prep → 21 … 27，可只跑指定步骤（见下） |
| `21_os_prep_ALL_NODES.sh` | 两节点 | rpm（从 ISO）、用户组、内核参数、limits、hosts、服务 |
| `22_sharedisk_check_ALL_NODES.sh` | 两节点 | 检查 `/dev/oracleasm/*` 为 `grid:asmadmin 0660` |
| `23_mkdir_unzip_NODE2_FIRST.sh` | 节点2 → 节点1 | 建目录；节点1 解压 GI/DB/OPatch/补丁、OL9 stubs |
| `24_gi_install.sh` | 节点1 | grid/oracle/root 互信、cvuqdisk、gridSetup -applyRU、两节点 root.sh、executeConfigTools |
| `25_db_install.sh` | 节点1 | DB 软件 runInstaller -applyRU + 两节点 root.sh |
| `26_crt_diskgroup.sh` | 节点1 | 建 +DATA、+FRA 磁盘组 |
| `27_createdb.sh` | 节点1 | dbca 建 RAC 库（非 CDB）、datapatch、utlrp、列出补丁 |
| `91_clear_rac.sh` | 两节点 | 反配置 CRS，删除 GI/DB 软件和 inventory |
| `92_clear_asm.sh` | 节点1 | 清空共享盘 ASM 盘头 |
| `99_destroy_vms.sh` | 宿主机 | 删除节点及系统盘；`--all` 删全部节点并清理共享盘、私网、DHCP/DNS 记录、存储池（`--keep-shared` 保留共享盘）；`YES=1` 不提示 |
| `rac.conf` | — | **唯一配置文件**：最前面是每次安装要改的（ENV_NAME、ISO、补丁号、节点表/IP、SCAN、库名、密码、虚拟机规格），后面是一般不用改的；宿主机脚本直接读，prep 时复制到节点 `/stage/rac.conf`。`RAC_CONF=/path/x.conf` 可指定另一份 |
| `lib.sh` | — | 1x/99 脚本的公共函数 |
| `setup_user_equ.ini` | 节点1 | 24 调用的 expect 脚本（sshUserSetup 互信） |
| `*.zip` `compat-*.rpm` | — | 安装介质和补丁，prep 时复制到节点 `/stage` |
| `doc/` `tools/` | — | 参考文档；`tools/parameter_setting.sql` 建库后可选的参数调整 |

`20_install_rac.sh` 的步骤：`prep 21 22 23 24 25 26 27`（默认全部），另有
`24root`（gridSetup 已成功、root.sh 未跑时从 root.sh 继续）、`clean`（91 + 92）、`status`。

```bash
./20_install_rac.sh 24 25 26 27                   # 从失败的步骤重跑
CLEAN_YES=1 ./20_install_rac.sh clean 21 22 23 24 25 26 27   # 卸掉 GI/DB 重装
./99_destroy_vms.sh ol96n2 && ./13_create_vm.sh ol96n2       # 重装一个节点
YES=1 ./99_destroy_vms.sh --all                              # 全部删除（含共享盘），从 00 重来
```

## 规划

| 主机名 | 公网 pub0 | 私网 priv0 | VIP |
|---|---|---|---|
| rhel102n1 | 192.168.122.11 | 192.168.101.11 | 192.168.122.21 |
| rhel102n2 | 192.168.122.12 | 192.168.101.12 | 192.168.122.22 |
| rhel102-scan | 192.168.122.31（单 IP，写入各节点 /etc/hosts，不经宿主机 DNS） | | |

- 每节点 4 vCPU、8G 内存、100G 系统盘（qcow2 稀疏）：`/` 40G、swap 8G、`/u01` 约 51G。
- 系统安装为 Server with GUI（`rac.conf` 的 `OS_ENV=graphical-server-environment`，开机进图形界面，virt-manager/spice 可直接看桌面）；改成 `minimal-environment` 即最小安装。
- 共享盘（virtio-scsi shareable，cache=none）：OCR01-03 各 5G → +OCR（NORMAL），DATA01 50G → +DATA，FRA01 30G → +FRA。
  虚拟机里 udev 按磁盘 serial 生成 `/dev/oracleasm/<名称>`。
- 数据库：`o19`（实例 o191/o192），非 CDB（rac.conf 的 PDB_NAME/PDB_PASSWORD 未使用），
  字符集 ZHS16GBK，SGA+PGA 3G，快速恢复区 +FRA 20G，非归档模式。
- 宿主机资源全部由 `rac.conf` 的 `ENV_NAME` 派生：目录 `/work/vm/$ENV_NAME/{os,shared,ks,logs}`，存储池 `$ENV_NAME-os` / `$ENV_NAME-shared`，私网 `$ENV_NAME-priv`（网桥 `virbr-$ENV_NAME`）。另建一套环境：复制一份 rac.conf，改 `ENV_NAME`、节点名/IP/MAC、`PRIV_PREFIX`、`SCAN_NAME`，用 `RAC_CONF=$PWD/xxx.conf ./00_install_all.sh`；`11_host_prep.sh` 发现名称、目录、网桥或网段与已有 libvirt 资源冲突会直接报错退出。
- 日志：宿主机 `/work/vm/$ENV_NAME/logs/`（建虚拟机、串口 console）、`/work/vm/$ENV_NAME/logs/rac/`（每步每节点一个）；
  节点1 `/tmp/gi_install.log`、`/tmp/gi_root.log`、`/tmp/db_install.log`、`/tmp/db_create.log`。

## 实测（2026-11-27，从空环境开始）

| 阶段 | 耗时 |
|---|---|
| 10 建两个节点（并行） | 10 分钟 |
| prep + 21 22 23 | 5 分钟 |
| 24 GI | 45 分钟 |
| 25 26 27 DB 软件 + 磁盘组 + 建库 | 77 分钟 |

结果：CRS 两节点 online，o191/o192 OPEN，datapatch SUCCESS，无效对象 0。

## OL/RHEL 10

参考 Oracle 文档 [Installing Oracle Database 19c on Oracle Linux 10 and Red Hat Enterprise Linux 10](https://docs.oracle.com/en/database/oracle/oracle-database/19/rnrdm/installing-oracle-database-19c-oracle-linux-10-and-red-hat-enterprise-linux-10.html)：
必须是 19.3 基础介质 + 安装时 `-applyRU` 19.32（或更新）RU + 指定 one-off，OPatch ≥ 12.2.0.1.52。

1. `rac.conf`：`ISO` 改为 `OracleLinux-R10-U2-x86_64-dvd.iso` 或 `rhel-10.2-x86_64-dvd.iso`（节点名/IP 可按需改）。
2. `rac.conf` 的补丁号用 19.32 那组（默认即是；19.28 那组在注释里），并把以下 zip 放到本目录：
   GI RU `p39467003`，one-off `p39894800 p39153061 p39388682 p39928540 p38622857`，`p6880880`（≥ 12.2.0.1.52），`p35775632`（stubs）。
3. 照常 `./00_install_all.sh`。

脚本里针对 10 的处理：

| 位置 | 处理 |
|---|---|
| `13_create_vm.sh` | 从 ISO 的 `.treeinfo` 取版本，`--os-variant` 用 `rhel10.x`；OL10 没有 `oracle-database-preinstall-19c`，自动改装 `oracle-ai-database-preinstall-26ai`（RHEL 无 Oracle 源，只告警） |
| `21_os_prep_ALL_NODES.sh` | 接受 10；rpm 列表同 9，去掉 EL10 已移除的 `compat-openssl11`（其余在 OL10.2/RHEL10.2 DVD 上都有）；GI_RU 不是 19.32 时告警 |
| `23_mkdir_unzip_NODE2_FIRST.sh` | 9 和 10 都解压 p35775632 的 stubs.tar |
| `24/25/27` | 9 和 10 都设 `CV_ASSUME_DISTID=OL8/RHEL8`；scp 包装加 `-O`（与 9 相同） |

## 注意
- 宿主机需要 ssh 公钥（`~/.ssh/id_ed25519.pub` 或 `id_rsa.pub`），kickstart 注入节点 root，后续全部免密执行。
- 24 中 sshUserSetup.sh 会覆盖 root 的 authorized_keys，`20_install_rac.sh` 会自动把宿主机公钥补回。
- 重建虚拟机后节点 host key 会变，手工 ssh 前先 `ssh-keygen -R 192.168.122.11`（.12 同理）。
- 必须用 BIOS（`FIRMWARE=bios`）：本机 edk2-ovmf 202608 下装好的 OL9 卡在 GRUB 之后。
- `99_destroy_vms.sh` 只删系统盘，不用 `--remove-all-storage`（光驱里的 ISO 也在存储池里，会被一起删掉）。
- 安装排错：安装阶段开了 sshd，可 `ssh root@<公网IP>` 看 `/tmp/anaconda.log`；串口输出 `/work/vm/$ENV_NAME/logs/console-<节点>.log`（root 权限）。
- `rac.conf` 里有明文密码：root `Oracle_123`，grid/oracle `!qaz@wsx`，sys `Welcome1_`。
- 旧的 `env.conf`、`setup.ini*` 已合并进 rac.conf，原文件放在 `doc/old_conf/`（不再使用）。
- 安装包 zip 约 10G，打包分享时通常不带，用前放回本目录。




19.32: 补丁冲突，不安装39894800(GI_MRP)
Following patches have conflicts. Please contact Oracle Support and get the merged patch of the patches :
39894800, 40258441

Conflicts/Supersets for each patch are:

Patch : 39894800

        Bug Conflict with 40258441
        Conflicting bugs are:
        27445388, 29994370, 31128119, 33331048, 30915682, 34571842, 35998403 ...

2026-11-29 10:38:13,036 SEVERE [1] oracle.opatchauto.core.binary.OACLogger -

opatchauto FAILED on some patches.
