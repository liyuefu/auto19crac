#!/usr/bin/env bash
# 在宿主机执行：把本目录的 21~27、91/92 脚本推到 KVM 两节点（10_install_vms.sh 建的 ol96n1/ol96n2），按顺序执行装好 19c RAC
#
#   ./20_install_rac.sh              全部步骤：prep 21 22 23 24 25 26 27
#   ./20_install_rac.sh 24 25        只执行指定步骤（失败后可从该步重跑）
#   ./20_install_rac.sh status       查看集群/数据库状态
#
# 步骤：
#   prep    两节点光驱插入 rac.conf 的 ISO（OL/RHEL 9、10；21 从 /dev/sr0 装 rpm），复制脚本/安装包到 /stage
#   21      两节点：rpm、用户组、内核参数、hosts、服务       21_os_prep_ALL_NODES.sh
#   22      两节点：检查共享盘 udev（kickstart 已生成）       22_sharedisk_check_ALL_NODES.sh
#   23      先节点2后节点1：建目录；节点1 解压 GI/DB/补丁    23_mkdir_unzip_NODE2_FIRST.sh
#   24      节点1：ssh 互信、cvuqdisk、gridSetup + root.sh   24_gi_install.sh
#   24root  24 的软件已装好但 root.sh 未执行时，从 root.sh 继续（不重跑 gridSetup）
#   25      节点1：DB 软件安装 + root.sh                     25_db_install.sh
#   26      节点1：建 DATA、FRA 磁盘组                       26_crt_diskgroup.sh
#   27      节点1：dbca 建 RAC 库 + datapatch                27_createdb.sh
#   clean   卸载 GI/DB 并清空 ASM 盘（91/92，重来：./20_install_rac.sh clean 21 22 23 24 ...）
set -euo pipefail
cd "$(dirname "$0")"
AUTO_DIR=$PWD
CONF=${RAC_CONF:-$AUTO_DIR/rac.conf}     # 唯一配置文件，复制到节点 /stage/rac.conf
source "$CONF"
LOG_DIR=$LOG_DIR/rac
mkdir -p "$LOG_DIR"
export LIBVIRT_DEFAULT_URI=qemu:///system

N1=$NODE1_HOSTNAME; N2=$NODE2_HOSTNAME
declare -A IP=([$N1]=$NODE1_PUBLIC_IP [$N2]=$NODE2_PUBLIC_IP)

SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
          -o BatchMode=yes -o ServerAliveInterval=60 -o ServerAliveCountMax=30)
log()  { echo -e "\033[0;34m[$(date +%T)]\033[0m $*"; }
die()  { echo -e "\033[1;31mERROR:\033[0m $*" >&2; exit 1; }
rsh()  { local n=$1; shift; ssh "${SSH_OPTS[@]}" root@"${IP[$n]}" "$@"; }

# 24 里 sshUserSetup.sh 配 root 互信时会覆盖 root 的 authorized_keys，宿主机的公钥会丢；
# 发现某节点 ssh 不通时，借另一节点（已有 root 互信）把宿主机公钥补回去
HOST_PUBKEY=$(cat ~/.ssh/id_ed25519.pub 2>/dev/null || cat ~/.ssh/id_rsa.pub)
fix_hostkey() {
  local n o
  for n in $N1 $N2; do
    rsh "$n" true 2>/dev/null && continue
    [[ $n == "$N1" ]] && o=$N2 || o=$N1
    log "[$n] 宿主机公钥丢失，通过 $o 补回"
    rsh "$o" "ssh -o BatchMode=yes -o StrictHostKeyChecking=no $n 'grep -qF \"$HOST_PUBKEY\" /root/.ssh/authorized_keys || echo \"$HOST_PUBKEY\" >> /root/.ssh/authorized_keys'" \
      || die "无法 ssh root@${IP[$n]}，也无法经 $o 修复"
  done
}

# 在节点上执行 /stage 下的脚本，输出同时写入宿主机日志
run_on() {  # node script
  local n=$1 s=$2 lf=$LOG_DIR/$2.$1.log
  log "[$n] $s  (日志 $lf)"
  set +e
  rsh "$n" "cd /stage && ${RUN_ENV:-} bash ./$s" 2>&1 | tee "$lf"
  local rc=${PIPESTATUS[0]}
  set -e
  return "$rc"
}

# 只在远端缺失或大小不同的时候复制
push() {  # node file...
  local n=$1; shift
  local f b rsize lsize
  for f in "$@"; do
    b=$(basename "$f"); lsize=$(stat -c %s "$f")
    rsize=$(rsh "$n" "stat -c %s /stage/$b 2>/dev/null" || true)
    if [[ $rsize == "$lsize" ]]; then continue; fi
    log "[$n] scp $b ($((lsize/1024/1024))MB)"
    scp -q "${SSH_OPTS[@]}" "$f" root@"${IP[$n]}":/stage/
  done
}

zip_of() {  # patch number -> 本地 zip 文件
  local z; z=$(ls "$AUTO_DIR"/p"$1"_*.zip 2>/dev/null | sed -n 1p)
  [[ -n $z ]] || die "缺少补丁 p$1_*.zip"
  echo "$z"
}

step_prep() {
  for n in $N1 $N2; do
    rsh "$n" true || die "无法 ssh root@${IP[$n]}"
    # 光驱插入 ISO（virt-install 安装完会弹出）
    local cd src
    read -r cd src < <(virsh domblklist "$n" --details | awk '$2=="cdrom" && !f{print $3, $4; f=1}')
    [[ -n $cd ]] || die "$n 没有光驱"
    if [[ $src == "-" ]]; then
      virsh change-media "$n" "$cd" "$ISO" --insert --live --config >/dev/null
    elif [[ $src != "$ISO" ]]; then
      virsh change-media "$n" "$cd" "$ISO" --update --live --config --force >/dev/null
    fi
    rsh "$n" "mkdir -p /stage; umount /mnt 2>/dev/null; true"
  done

  local common=( "$AUTO_DIR"/2[1-7]_*.sh "$AUTO_DIR"/9[12]_*.sh
                 "$AUTO_DIR"/setup_user_equ.ini "$AUTO_DIR"/compat-*.rpm "$AUTO_DIR"/p35775632_*.zip )
  local soft=( "$AUTO_DIR"/LINUX.X64_193000_grid_home.zip "$AUTO_DIR"/LINUX.X64_193000_db_home.zip
               "$(ls "$AUTO_DIR"/p6880880_*.zip)" "$(zip_of "$GI_RU")" )
  local p
  for p in ${GI_MRP:-} ${DB_DPBP:-} ${OJVM:-} ${GI_ONEOFF//,/ } ${DB_ONEOFF//,/ }; do
    soft+=("$(zip_of "$p")")
  done
  mapfile -t soft < <(printf '%s\n' "${soft[@]}" | sort -u)

  local need=0; for f in "${soft[@]}"; do need=$((need + $(stat -c %s "$f"))); done
  local avail; avail=$(rsh "$N1" "df -B1 --output=avail /stage | tail -1")
  log "节点1 /stage 需要约 $((need*2/1024/1024/1024))G（zip + 解压），可用 $((avail/1024/1024/1024))G"

  for n in $N1 $N2; do
    push "$n" "${common[@]}"
    scp -q "${SSH_OPTS[@]}" "$CONF" root@"${IP[$n]}":/stage/rac.conf
  done
  push "$N1" "${soft[@]}"      # 安装包只放节点1
  log "prep 完成"
}

step_21() { run_on "$N1" 21_os_prep_ALL_NODES.sh && run_on "$N2" 21_os_prep_ALL_NODES.sh; }
step_22() { run_on "$N1" 22_sharedisk_check_ALL_NODES.sh && run_on "$N2" 22_sharedisk_check_ALL_NODES.sh; }
step_23() {
  run_on "$N2" 23_mkdir_unzip_NODE2_FIRST.sh
  run_on "$N1" 23_mkdir_unzip_NODE2_FIRST.sh
  rsh "$N1" "test -x $GI_HOME/gridSetup.sh && test -x $DB_HOME/runInstaller && ls -d /stage/patch/$GI_RU/$GI_RU" \
    || die "23 解压不完整，查看 $LOG_DIR/23_*.log 和节点1 /tmp/unzip_*.log"
}
step_24() {
  run_on "$N1" 24_gi_install.sh || true      # 脚本返回值不可靠，下面按集群状态判断
  check_24
}
# gridSetup 软件安装已成功、但 root.sh 没跑（例如 24 中途被打断）时，从 root.sh 继续
step_24root() {
  RUN_ENV=GI_SKIP_SETUP=1 run_on "$N1" 24_gi_install.sh || true
  check_24
}
check_24() {
  fix_hostkey
  rsh "$N1" "tail -30 /tmp/gi_install.log; echo; tail -5 /tmp/gi_root.log /tmp/node2_gi_root.log 2>/dev/null; tail -15 /tmp/after_root_config.log" \
    | tee -a "$LOG_DIR/24_gi_install.sh.$N1.log"
  rsh "$N1" "$GI_HOME/bin/crsctl check cluster -all && $GI_HOME/bin/olsnodes -n -s" \
    || die "GI 未正常运行，查看节点1 /tmp/gi_install.log /tmp/gi_root.log /tmp/node2_gi_root.log"
}
step_25() {
  run_on "$N1" 25_db_install.sh || true
  rsh "$N1" "tail -20 /tmp/db_install.log"
  for n in $N1 $N2; do
    rsh "$n" "test -x $DB_HOME/bin/oracle && grep -q '$DB_HOME' $ORA_INVENTORY/ContentsXML/inventory.xml" \
      || die "[$n] DB 软件未装好，查看节点1 /tmp/db_install.log"
  done
}
step_26() {
  run_on "$N1" 26_crt_diskgroup.sh
  rsh "$N1" "su - grid -c 'asmcmd lsdg'" | tee -a "$LOG_DIR/26_crt_diskgroup.sh.$N1.log"
  rsh "$N1" "su - grid -c 'asmcmd lsdg $DATA_NAME'" >/dev/null || die "磁盘组 $DATA_NAME 未建成"
}
step_27() {
  run_on "$N1" 27_createdb.sh || true
  step_status
  rsh "$N1" "su - oracle -c 'srvctl status database -d $DB_NAME'" | grep "is running on node $N2" >/dev/null \
    || die "数据库未在两节点运行，查看节点1 /tmp/db_create.log 和 $DB_BASE/cfgtoollogs/dbca/"
}
step_clean() {   # 卸掉 GI/DB（含失败的 root.sh），清空 ASM 盘头；之后从 21 重跑。默认流程不包含此步
  if [[ ${CLEAN_YES:-} != 1 ]]; then
    read -rp "将删除两节点的 GI/DB 安装并清空共享盘 ASM 头，输入 yes 确认: " a
    [[ $a == yes ]] || die "已取消"
  fi
  run_on "$N2" 91_clear_rac.sh || true
  run_on "$N1" 91_clear_rac.sh || true
  run_on "$N1" 92_clear_asm.sh
}

step_status() {
  rsh "$N1" "$GI_HOME/bin/crsctl stat res -t 2>/dev/null | head -80; su - oracle -c 'srvctl status database -d $DB_NAME' 2>/dev/null" || true
}

steps=("$@"); ((${#steps[@]})) || steps=(prep 21 22 23 24 25 26 27)
for s in "${steps[@]}"; do
  declare -F "step_$s" >/dev/null || die "未知步骤: $s"
  log "========== 步骤 $s =========="
  fix_hostkey
  "step_$s"
done
log "完成: ${steps[*]}"
