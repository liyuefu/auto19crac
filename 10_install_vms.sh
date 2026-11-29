#!/usr/bin/env bash
# 一键：宿主机准备 -> 共享盘 -> 静默安装所有节点 -> 检查
#   ./10_install_vms.sh              顺序安装（宿主机内存小，默认）
#   PARALLEL=1 ./10_install_vms.sh   并行安装所有节点
source "$(dirname "$0")/lib.sh"
cd "$SCRIPT_DIR"
PARALLEL=${PARALLEL:-0}

# 内存提示
host_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
need_mb=$(( VM_MEM * ${#NODES[@]} ))
(( need_mb > host_mb * 9 / 10 )) && log "注意: 节点内存合计 ${need_mb}MB，宿主机 ${host_mb}MB，内存紧张"

./11_host_prep.sh
./12_shared_disks.sh

mkdir -p "$LOG_DIR"
pids=(); names=()
for vm in $(node_names); do
  if vm_exists "$vm"; then log "$vm 已存在，跳过安装"; continue; fi
  lf=$LOG_DIR/install-$vm.log
  if [[ $PARALLEL == 1 ]]; then
    log "后台安装 $vm，日志: $lf"
    ./13_create_vm.sh "$vm" >"$lf" 2>&1 & pids+=($!); names+=("$vm")
    sleep 20   # 错开启动，避免同时解包 ISO
  else
    ./13_create_vm.sh "$vm" 2>&1 | tee "$lf"
  fi
done
fail=0
for i in "${!pids[@]}"; do
  wait "${pids[$i]}" && log "${names[$i]} 安装完成" || { log "${names[$i]} 安装失败，见 $LOG_DIR/install-${names[$i]}.log"; fail=1; }
done
((fail)) && exit 1

./14_check_vms.sh
log "全部完成。下一步：./20_install_rac.sh 安装 19c RAC"
