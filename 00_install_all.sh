#!/usr/bin/env bash
# 一键：建两个 KVM 节点（10）→ 装 19c RAC（20），约 2.5 小时
#   ./00_install_all.sh                 全流程（节点并行安装）
#   PARALLEL=0 ./00_install_all.sh      节点顺序安装（宿主机内存小时用）
set -euo pipefail
cd "$(dirname "$0")"
export RAC_CONF=${RAC_CONF:-$PWD/rac.conf}
LOG_DIR=$(source "$RAC_CONF"; echo "$LOG_DIR"); mkdir -p "$LOG_DIR"
PARALLEL=${PARALLEL:-1} ./10_install_vms.sh 2>&1 | tee "$LOG_DIR/10_install_vms.log"
./20_install_rac.sh 2>&1 | tee "$LOG_DIR/20_install_rac.log"
