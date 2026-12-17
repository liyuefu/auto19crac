# auto19crac（生产环境版）：双节点 Oracle 19c RAC 静默安装

在两台**已装好操作系统**的服务器（物理机或已有虚拟机）上静默安装 19c RAC：
GI + DB 软件（安装时 `-applyRU` + one-off）、+OCR/+DATA/+FRA 磁盘组、RAC 数据库（非 CDB）。
不建虚拟机，也不需要额外的管理机：所有脚本在**节点1**以 root 执行，节点2 由节点1 经 root ssh 操作。

> KVM 虚拟机一键版（宿主机建虚拟机 + 装 RAC）在 `auto19ckvmrac` 分支。

```bash
# 节点1，root，在 tmux/screen 里执行（全程约 2 小时，终端断开会中断安装）
cd /stage
vi rac.conf                     # 按实际环境修改
./00_install_rac.sh check       # 先只做检查，全部 OK 再继续
./00_install_rac.sh             # 全部步骤：check prep 21 22 23 24 25 26 27
./00_install_rac.sh status      # 查看集群和数据库状态
```

## 安装前准备（脚本不做，需要先完成）

| 项目 | 要求 |
|---|---|
| 操作系统 | RHEL/OL 7、8、9、10，两节点版本一致；OL/RHEL 10 必须用 19.32 及以上 RU（见下文） |
| 主机名 | `hostname -s` 与 `rac.conf` 的 `NODES` 一致 |
| 网络 | 公网、私网 IP 已配置在 `PUB_IF`/`PRIV_IF` 上，两节点网卡名相同；VIP、SCAN IP 已分配且未被使用 |
| SCAN | 生产推荐 DNS 解析 3 个 IP（`SCAN_IP` 留空）；测试可用单 IP 写 /etc/hosts（`SCAN_IP` 填一个 IP） |
| 共享盘 | 两节点都能看到同一组 LUN（整盘、无分区）；多路径环境用 `/dev/mapper/<别名>` |
| 资源 | 内存 ≥ 8G，swap ≥ 4G，`/u01` 可用 ≥ 50G，节点1 `/stage` 可放下安装包并解压补丁 |
| root ssh | sshd 允许 root 登录（`PermitRootLogin yes`）；节点1 root 免密到节点2：`ssh-copy-id root@<节点2公网IP>` |
| 时间 | `TIME_SYNC=chrony`（默认）需 chronyd 已配置 NTP 服务器 |
| 软件源 | `YUM_SOURCE=iso`：DVD ISO 放到节点1（默认 `/stage/<ISO>`，prep 复制到节点2），或光驱插入介质；`YUM_SOURCE=system`：系统已有可用 yum 源 |
| 介质 | 本目录整体放到节点1 `/stage`，再放入 GI/DB 基础包、OPatch、RU、one-off 等 zip（见「补丁」） |

## 文件与编号

| 文件 | 在哪执行 | 作用 |
|---|---|---|
| `00_install_rac.sh [步骤]` | 节点1 | 一键：check → prep → 21 … 27，可只跑指定步骤 |
| `10_precheck_ALL_NODES.sh` | 两节点 | 只读检查：主机名、OS、内存/swap/空间、网卡与 IP、子网、互通、私网 MTU、VIP/SCAN 未占用、时间同步、共享盘是否可见/已有签名 |
| `21_os_prep_ALL_NODES.sh` | 两节点 | rpm、用户组（固定 UID/GID 重建 oracle/grid）、内核参数、limits、/etc/hosts、THP、服务 |
| `22_sharedisk_ALL_NODES.sh` | 节点1 → 节点2 | 节点1 按盘的唯一标识生成 udev 规则，复制到节点2，两节点生成并检查 `/dev/oracleasm/<名称>` |
| `23_mkdir_unzip_NODE2_FIRST.sh` | 节点2 → 节点1 | 建目录；节点1 解压 GI/DB/OPatch/补丁、EL9/10 stubs |
| `24_gi_install.sh` | 节点1 | grid/oracle/root 互信、cvuqdisk、gridSetup -applyRU、两节点 root.sh、executeConfigTools |
| `25_db_install.sh` | 节点1 | DB 软件 runInstaller -applyRU + 两节点 root.sh |
| `26_crt_diskgroup.sh` | 节点1 | 建 +DATA、+FRA 磁盘组 |
| `27_createdb.sh` | 节点1 | dbca 建 RAC 库（非 CDB）、datapatch、utlrp、列出补丁 |
| `91_clear_rac.sh` | 两节点 | 反配置 CRS，删除 GI/DB 软件（`/u01/app`）和 inventory |
| `92_clear_asm.sh` | 节点1 | 清空 `/dev/oracleasm/*` 前 100M（ASM 盘头） |
| `rac.conf` | — | **唯一配置文件**，prep 时复制到节点2 `/stage/rac.conf` |
| `setup_user_equ.ini` | 节点1 | 24 调用的 expect 脚本（sshUserSetup 互信） |

`00_install_rac.sh` 的步骤：`check prep 21 22 23 24 25 26 27`（默认全部），另有
`24root`（gridSetup 已成功、root.sh 未跑时从 root.sh 继续）、`clean`（91 + 92）、`status`。

```bash
./00_install_rac.sh 24 25 26 27                    # 从失败的步骤重跑
ASM_FORCE=1 ./00_install_rac.sh 22                 # 共享盘上有旧签名，确认可覆盖
./00_install_rac.sh clean 21 22 23 24 25 26 27     # 卸掉 GI/DB、清空 ASM 盘头后重装（会要求输入 yes）
```

日志：节点1 `/stage/logs/<脚本>.<节点>.log`；安装细节在节点1 `/tmp/gi_install.log`、`/tmp/gi_root.log`、
`/tmp/node2_gi_root.log`、`/tmp/db_install.log`、`/tmp/db_create.log`。

## rac.conf 要改的部分

- `NODES`：主机名、公网 IP、私网 IP、VIP；`PUB_IF`/`PRIV_IF`；`PUBLIC_SUBNET`/`PRIVATE_SUBNET`（按实际掩码的网络地址）。
- `SCAN_NAME`、`SCAN_IP`（留空走 DNS）、`CLUSTER_NAME`、`DOMAIN`。
- `ASM_DISKS`：`名称 设备`。名称前缀决定磁盘组：`OCR*` → +OCR（`OCR_REDUNDANCY=NORMAL` 需 3 块），`DATA*` → +DATA，`FRA*` → +FRA。
- `YUM_SOURCE`/`ISO`、`TIME_SYNC`、`FIREWALL`。
- 补丁号（`GI_RU` 等）、`DB_NAME`、`CHARACTERSET`、`TOTALMEMORY`、`FRASIZE`、密码。

## 对系统做的修改（生产环境请先评估）

| 位置 | 修改 |
|---|---|
| 用户组 | 删除并按固定 UID/GID 重建 oracle(54321)、grid(54331) 及 oinstall/dba/asm* 等组（含家目录）；已存在 `/etc/oraInst.loc` 时 21 拒绝执行 |
| 软件源 | `YUM_SOURCE=iso` 时挂载 ISO 到 `/media/auto19crac-iso`，原 repo 暂时移到 `bak.auto19crac/`，装完 rpm 还原并卸载 |
| `/etc/hosts` | 备份为 `/etc/hosts.auto19crac.<时间>`；删除与 RAC 主机名重复的行，写入 `# BEGIN/END auto19crac` 段，其它行保留 |
| 内核 | `/etc/sysctl.d/97-oracledatabase-sysctl.conf`；grubby 加 `transparent_hugepage=never numa=off`（重启后生效，当前立即关闭 THP） |
| limits | `/etc/security/limits.d/99-grid-oracle-limits.conf`、`/etc/profile.d/oracle-grid.sh`、`/etc/pam.d/login` |
| 服务 | 停用 avahi、tuned；`FIREWALL=disabled` 时停用 firewalld；`TIME_SYNC=ctss` 时停用 chronyd；SELinux 改为 disabled（需重启） |
| udev | `/etc/udev/rules.d/99-oracle-asmdevices.rules`（已有不同内容时先备份） |
| scp | EL8+ 把 `/usr/bin/scp` 换成加 `-T`/`-O` 的包装脚本（原文件 `/usr/bin/scp.orig`，Doc ID 2555697.1），GI 安装要用 |
| ssh | 24 的 sshUserSetup.sh 为 grid/oracle/root 配置两节点互信 |

## 补丁

19.32（默认，OL/RHEL 8、9、10）参考 [Installing Oracle Database 19c on Oracle Linux 10 and Red Hat Enterprise Linux 10](https://docs.oracle.com/en/database/oracle/oracle-database/19/rnrdm/installing-oracle-database-19c-oracle-linux-10-and-red-hat-enterprise-linux-10.html)：
19.3 基础介质 + 安装时 `-applyRU` 19.32 RU + 指定 one-off，OPatch ≥ 12.2.0.1.52。放到 `/stage`：

- `LINUX.X64_193000_grid_home.zip`、`LINUX.X64_193000_db_home.zip`
- `p6880880`（OPatch）、GI RU `p39467003`、DPBP `p39657094`
- one-off `p39894800 p39153061 p39388682 p39928540 p38622857`
- `p35775632`（EL9/10 stubs，仓库已带）

19.28 那组补丁号在 `rac.conf` 注释里。19.32 下 GI MRP `40196144` 与 one-off `39894800` 冲突（opatchauto 报 Bug Conflict），默认不装 MRP。

## 注意

- 在 tmux/screen 里执行：`00_install_rac.sh` 在本机前台运行各步骤，终端断开会中断安装。
- 22 发现盘上已有文件系统/ASM/分区签名会退出，`92_clear_asm.sh` 和 `clean` 会清空共享盘盘头：确认盘上没有在用数据。
- 共享盘按唯一标识匹配：dm 设备用 `DM_UUID`，普通盘用 `ID_SERIAL`（VMware 需开启 `disk.EnableUUID`）。多路径的单条路径（`/dev/sdX`）会被拒绝，请用 `/dev/mapper/<别名>`。
- `rac.conf` 里是明文密码，装完后修改或删除 `/stage/rac.conf`（两节点）。
- SELinux、THP 的启动参数需要重启生效；装完找维护窗口重启一次两节点。

## 分支

本仓库有 3 个分支，各自是独立的产品线，**互不合并**；共同的修改用 `cherry-pick` 搬到其他分支。

| 分支 | 用途 | 入口 | 配置 |
|---|---|---|---|
| `main` | **生产环境版**（本分支）：两台已装好 OS 的服务器，在节点1以 root 执行，不建虚拟机 | `00_install_rac.sh` | `rac.conf` |
| `auto19ckvmrac` | **KVM 一键版**：宿主机（Manjaro + libvirt）建两台虚拟机，再装 RAC | `00_install_all.sh` | `rac.conf` |
| `auto19crac-classic` | **经典版**（旧）：手工按步骤 01…09 执行 | `01_create_vm.sh` … `09-createdb.sh` | `config.ini` → `setup.ini` |

```
2026-07-03  经典版基线
   ├──────────────► auto19crac-classic
2026-11-29  重写为 KVM 一键安装脚本（rac.conf + 编号步骤脚本）
   ├──────────────► auto19ckvmrac
2026-11-29  改成生产环境版：节点1直接执行，不建虚拟机（PR #1 合并）
   └──────────────► main
```

main 由 auto19ckvmrac 派生：去掉宿主机建虚拟机的 `1x` 脚本，增加 `10_precheck_ALL_NODES.sh`，共享盘改为按唯一标识生成 udev 规则（`22_sharedisk_ALL_NODES.sh`）。两个分支的 `2x` 装 RAC 脚本和 `9x` 清理脚本同名、大部分相同（`23`、`25`、`26`、`92` 完全一致），修改时注意两边同步。
