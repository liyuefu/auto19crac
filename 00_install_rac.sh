#!/usr/bin/env bash
# 在节点1以 root 执行：本机即节点1，节点2 经 root ssh 执行，按顺序装好 19c RAC
#
# 前提（见 README「安装前准备」）：
#   - 本目录（脚本 + rac.conf + 安装包/补丁 zip）放在节点1的 /stage
#   - 两节点主机名、公网/私网 IP 已按 rac.conf 配好；共享盘两节点都可见
#   - 节点1 root 可免密 ssh 到节点2：ssh-copy-id root@<节点2公网IP>
#   - 安装耗时约 2 小时，建议在 tmux/screen 里执行，防止终端断开中断安装
#
#   ./00_install_rac.sh              全部步骤：check prep 21 22 23 24 25 26 27
#   ./00_install_rac.sh 24 25        只执行指定步骤（失败后可从该步重跑）
#   ./00_install_rac.sh status       查看集群/数据库状态
#
# 步骤：
#   check   两节点：主机名、网卡/IP、互通、VIP/SCAN 未被占用、共享盘、内存/swap/空间（10_precheck_ALL_NODES.sh）
#   prep    复制脚本、rac.conf 到节点2 /stage（YUM_SOURCE=iso 时连同 ISO）
#   21      两节点：rpm、用户组、内核参数、hosts、服务       21_os_prep_ALL_NODES.sh
#   22      节点1 生成 ASM udev 规则 → 复制到节点2；两节点检查 /dev/oracleasm   22_sharedisk_ALL_NODES.sh
#   23      先节点2后节点1：建目录；节点1 解压 GI/DB/补丁    23_mkdir_unzip_NODE2_FIRST.sh
#   24      节点1：ssh 互信、cvuqdisk、gridSetup + root.sh   24_gi_install.sh
#   24root  24 的软件已装好但 root.sh 未执行时，从 root.sh 继续（不重跑 gridSetup）
#   25      节点1：DB 软件安装 + root.sh                     25_db_install.sh
#   26      节点1：建 DATA、FRA 磁盘组                       26_crt_diskgroup.sh
#   27      节点1：dbca 建 RAC 库 + datapatch                27_createdb.sh
#   clean   卸载 GI/DB 并清空 ASM 盘（91/92，重来：./00_install_rac.sh clean 21 22 23 24 ...）
set -euo pipefail
cd "$(dirname "$0")"
[[ $PWD == /stage ]] || { echo "ERROR: 本目录必须是 /stage（当前 $PWD）" >&2; exit 1; }
[[ $(id -u) == 0 ]] || { echo "ERROR: 请以 root 执行" >&2; exit 1; }
source ./rac.conf
mkdir -p "$LOG_DIR"

N1=$NODE1_HOSTNAME; N2=$NODE2_HOSTNAME
[[ $(hostname -s) == "$N1" ]] || { echo "ERROR: 必须在节点1 $N1 上执行（当前 $(hostname -s)）" >&2; exit 1; }
declare -A IP=([$N1]=$NODE1_PUBLIC_IP [$N2]=$NODE2_PUBLIC_IP)

SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=10
          -o ServerAliveInterval=60 -o ServerAliveCountMax=30)
log()  { echo -e "\033[0;34m[$(date +%T)]\033[0m $*"; }
die()  { echo -e "\033[1;31mERROR:\033[0m $*" >&2; exit 1; }

# 在节点上执行命令：节点1 本机执行，节点2 经 ssh
rsh() {
  local n=$1; shift
  if [[ $n == "$N1" ]]; then bash -c "$*"; else ssh "${SSH_OPTS[@]}" root@"${IP[$n]}" "$@"; fi
}

# 在节点上执行 /stage 下的脚本，输出同时写入 $LOG_DIR
run_on() {  # node script
  local n=$1 s=$2 lf=$LOG_DIR/$2.$1.log
  log "[$n] $s  (日志 $lf)"
  set +e
  rsh "$n" "cd /stage && ${RUN_ENV:-} bash ./$s" 2>&1 | tee "$lf"
  local rc=${PIPESTATUS[0]}
  set -e
  return "$rc"
}

# 复制到节点2 /stage：只在远端缺失或大小不同的时候复制
push2() {  # file...
  local f b rsize lsize
  for f in "$@"; do
    b=$(basename "$f"); lsize=$(stat -L -c %s "$f")
    rsize=$(rsh "$N2" "stat -c %s /stage/$b 2>/dev/null" || true)
    [[ $rsize == "$lsize" ]] && continue
    log "[$N2] scp $b ($((lsize/1024/1024))MB)"
    scp -q "${SSH_OPTS[@]}" "$f" root@"${IP[$N2]}":/stage/
  done
}

zip_of() {  # patch number -> 本地 zip 文件
  local z; z=$(ls /stage/p"$1"_*.zip 2>/dev/null | sed -n 1p)
  [[ -n $z ]] || die "缺少补丁 /stage/p$1_*.zip"
  echo "$z"
}

check_ssh() {
  ssh "${SSH_OPTS[@]}" root@"${IP[$N2]}" true 2>/dev/null \
    || die "节点1 root 无法免密 ssh 到节点2 ${IP[$N2]}，先执行: ssh-copy-id root@${IP[$N2]}"
}

step_check() {
  check_ssh
  rsh "$N2" "mkdir -p /stage"
  scp -q "${SSH_OPTS[@]}" /stage/rac.conf /stage/10_precheck_ALL_NODES.sh root@"${IP[$N2]}":/stage/
  local rc=0
  run_on "$N1" 10_precheck_ALL_NODES.sh || rc=1
  run_on "$N2" 10_precheck_ALL_NODES.sh || rc=1
  ((rc == 0)) || die "检查未通过，按上面的 FAIL 项修正后重跑（./00_install_rac.sh check）"
}

step_prep() {
  check_ssh
  # 安装介质只放节点1，这里只检查齐全
  local soft=( /stage/LINUX.X64_193000_grid_home.zip /stage/LINUX.X64_193000_db_home.zip
               "$(ls /stage/p6880880_*.zip 2>/dev/null | sed -n 1p)" "$(zip_of "$GI_RU")" /stage/p35775632_*.zip )
  local p f
  for p in ${GI_MRP:-} ${DB_DPBP:-} ${OJVM:-} ${GI_ONEOFF//,/ } ${DB_ONEOFF//,/ }; do
    soft+=("$(zip_of "$p")")
  done
  mapfile -t soft < <(printf '%s\n' "${soft[@]}" | sort -u)
  for f in "${soft[@]}"; do [[ -f $f ]] || die "缺少安装介质: ${f:-p6880880_*.zip}"; done
  local need=0; for f in "${soft[@]}"; do need=$((need + $(stat -L -c %s "$f"))); done
  local avail; avail=$(df -B1 --output=avail /stage | tail -1)
  log "节点1 /stage 解压需要约 $((need/1024/1024/1024))G，可用 $((avail/1024/1024/1024))G"
  ((avail > need)) || die "节点1 /stage 空间不足"

  rsh "$N2" "mkdir -p /stage"
  push2 /stage/2[1-7]_*.sh /stage/9[12]_*.sh /stage/setup_user_equ.ini /stage/compat-*.rpm
  scp -q "${SSH_OPTS[@]}" /stage/rac.conf root@"${IP[$N2]}":/stage/rac.conf
  if [[ $YUM_SOURCE == iso && -n ${ISO:-} ]]; then
    [[ -f $ISO ]] || die "rac.conf 的 ISO 不存在: $ISO"
    push2 "$ISO"     # 节点2 的 21 从 /stage/<ISO 文件名> 挂载
  fi
  log "prep 完成"
}

step_21() { run_on "$N1" 21_os_prep_ALL_NODES.sh && run_on "$N2" 21_os_prep_ALL_NODES.sh; }
step_22() {
  run_on "$N1" 22_sharedisk_ALL_NODES.sh      # 生成 /stage/99-oracle-asmdevices.rules 并生效
  push2 /stage/99-oracle-asmdevices.rules
  run_on "$N2" 22_sharedisk_ALL_NODES.sh
}
step_23() {
  run_on "$N2" 23_mkdir_unzip_NODE2_FIRST.sh
  run_on "$N1" 23_mkdir_unzip_NODE2_FIRST.sh
  rsh "$N1" "test -x $GI_HOME/gridSetup.sh && test -x $DB_HOME/runInstaller && ls -d /stage/patch/$GI_RU/$GI_RU" \
    || die "23 解压不完整，查看 $LOG_DIR/23_*.log 和 /tmp/unzip_*.log"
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
  check_ssh
  { tail -30 /tmp/gi_install.log; echo; tail -5 /tmp/gi_root.log /tmp/node2_gi_root.log 2>/dev/null; tail -15 /tmp/after_root_config.log; } \
    2>/dev/null | tee -a "$LOG_DIR/24_gi_install.sh.$N1.log"
  "$GI_HOME/bin/crsctl" check cluster -all && "$GI_HOME/bin/olsnodes" -n -s \
    || die "GI 未正常运行，查看 /tmp/gi_install.log /tmp/gi_root.log /tmp/node2_gi_root.log"
}
step_25() {
  run_on "$N1" 25_db_install.sh || true
  tail -20 /tmp/db_install.log
  for n in $N1 $N2; do
    rsh "$n" "test -x $DB_HOME/bin/oracle && grep -q '$DB_HOME' $ORA_INVENTORY/ContentsXML/inventory.xml" \
      || die "[$n] DB 软件未装好，查看 /tmp/db_install.log"
  done
}
step_26() {
  run_on "$N1" 26_crt_diskgroup.sh
  su - grid -c 'asmcmd lsdg' | tee -a "$LOG_DIR/26_crt_diskgroup.sh.$N1.log"
  su - grid -c "asmcmd lsdg $DATA_NAME" >/dev/null || die "磁盘组 $DATA_NAME 未建成"
}
step_27() {
  run_on "$N1" 27_createdb.sh || true
  step_status
  su - oracle -c "srvctl status database -d $DB_NAME" | grep "is running on node $N2" >/dev/null \
    || die "数据库未在两节点运行，查看 /tmp/db_create.log 和 $DB_BASE/cfgtoollogs/dbca/"
}
step_clean() {   # 卸掉 GI/DB（含失败的 root.sh），清空 ASM 盘头；之后从 21 重跑。默认流程不包含此步
  echo "将删除两节点的 GI/DB 安装（/u01/app），并清空以下共享盘的前 100M（ASM 盘头）："
  ls -lL $DISKDISCOVERYSTRING 2>/dev/null || true
  if [[ ${CLEAN_YES:-} != 1 ]]; then
    read -rp "生产环境请确认这些盘上没有在用的数据，输入 yes 确认: " a
    [[ $a == yes ]] || die "已取消"
  fi
  check_ssh
  run_on "$N2" 91_clear_rac.sh || true
  run_on "$N1" 91_clear_rac.sh || true
  run_on "$N1" 92_clear_asm.sh
}

step_status() {
  { "$GI_HOME/bin/crsctl" stat res -t 2>/dev/null | head -80; su - oracle -c "srvctl status database -d $DB_NAME" 2>/dev/null; } || true
}

steps=("$@"); ((${#steps[@]})) || steps=(check prep 21 22 23 24 25 26 27)
for s in "${steps[@]}"; do declare -F "step_$s" >/dev/null || die "未知步骤: $s"; done
for s in "${steps[@]}"; do
  log "========== 步骤 $s =========="
  "step_$s"
done
log "完成: ${steps[*]}"
