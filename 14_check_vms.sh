#!/usr/bin/env bash
# 安装后检查：SSH、网络互通、SCAN 解析、ASM 共享盘、预装包
# 用法: ./14_check_vms.sh [节点名...]   默认检查全部节点
source "$(dirname "$0")/lib.sh"

SSH=(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 -o BatchMode=yes)
nodes=("$@"); ((${#nodes[@]})) || mapfile -t nodes < <(node_names)

# 先等所有节点都能 ssh（并行安装时另一个节点可能还在重启），再做互通检查
for vm in $(node_names); do
  get_node "$vm"
  for i in {1..60}; do "${SSH[@]}" root@"$N_PUB" true 2>/dev/null && break; sleep 5; done
done
rc=0
for vm in "${nodes[@]}"; do
  get_node "$vm"
  echo "================ $vm ($N_PUB) ================"
  "${SSH[@]}" root@"$N_PUB" "bash -s -- $(printf '%q ' "$(node_names | xargs)" "$SCAN_NAME" "$SCAN_IP" "$(preinstall_pkg)")" <<'EOS' || rc=1
nodes=$1; scan=$2; scanip=$3; pkg=$4; ok=0
chk() { if eval "$2" >/dev/null 2>&1; then echo "  OK   $1"; else echo "  FAIL $1"; ok=1; fi; }
echo "hostname: $(hostname -f)   kernel: $(uname -r)"; ip -br -4 a | grep -v "^lo" | sed "s/^/  /"
for n in $nodes; do
  chk "ping $n"      "ping -c1 -W2 $n"
  chk "ping $n-priv" "ping -c1 -W2 -M do -s 8972 $n-priv"   # 校验 MTU 9000
done
chk "SCAN $scan 解析为 $scanip（/etc/hosts）" "[ \"\$(getent ahostsv4 $scan | awk '{print \$1}' | sort -u | xargs)\" = $scanip ]"
[ -n "$pkg" ] && { rpm -q $pkg >/dev/null 2>&1 && echo "  OK   $pkg 已安装" || echo "  WARN $pkg 未安装（RHEL 无 Oracle 源时正常，21 会装 rpm、设内核参数）"; }
chk "THP=never" "grep -q '\[never\]' /sys/kernel/mm/transparent_hugepage/enabled"
echo "  ASM 共享盘:"
ls -lL /dev/oracleasm/ 2>/dev/null | sed 's/^/    /' || { echo "  FAIL /dev/oracleasm 不存在"; ok=1; }
exit $ok
EOS
done
exit $rc
