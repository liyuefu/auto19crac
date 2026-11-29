# 公共函数，被各脚本 source
set -euo pipefail
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "${RAC_CONF:-$SCRIPT_DIR/rac.conf}"   # 唯一配置文件，RAC_CONF 可指定另一份
export LIBVIRT_DEFAULT_URI=qemu:///system   # 当前用户在 libvirt 组，无需 sudo

log()  { echo "[$(date +%H:%M:%S)] $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }

node_names() { local n; for n in "${NODES[@]}"; do echo "${n%% *}"; done; }

# get_node <name> -> 设置 N_NAME N_PUB N_PRIV N_VIP N_PUBMAC N_PRIVMAC
get_node() {
  local n
  for n in "${NODES[@]}"; do
    read -r N_NAME N_PUB N_PRIV N_VIP N_PUBMAC N_PRIVMAC <<<"$n"
    [[ $N_NAME == "$1" ]] && return 0
  done
  die "配置文件的 NODES 中没有节点: $1"
}

# 所有节点共用的 /etc/hosts 片段
hosts_block() {
  local n name pub priv vip x
  echo "# ---- RAC public ----"
  for n in "${NODES[@]}"; do read -r name pub priv vip x <<<"$n"; echo "$pub   $name.$DOMAIN $name"; done
  echo "# ---- RAC private ----"
  for n in "${NODES[@]}"; do read -r name pub priv vip x <<<"$n"; echo "$priv   $name-priv.$DOMAIN $name-priv"; done
  echo "# ---- RAC VIP ----"
  for n in "${NODES[@]}"; do read -r name pub priv vip x <<<"$n"; echo "$vip   $name-vip.$DOMAIN $name-vip"; done
  echo "# ---- RAC SCAN（单 IP，hosts 解析）----"
  echo "$SCAN_IP   $SCAN_NAME.$DOMAIN $SCAN_NAME"
}

vm_exists() { virsh dominfo "$1" &>/dev/null; }

# 宿主机公钥（注入节点 root），找不到就报错：没有它后续脚本无法免密 ssh
host_pubkey_file() {
  local f
  for f in ${SSH_PUBKEY_FILE:-} ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub; do
    f=${f/#\~/$HOME}; [[ -f $f ]] && { echo "$f"; return 0; }
  done
  die "找不到 ssh 公钥，先执行 ssh-keygen -t ed25519"
}

# ISO 的发行版信息（读 .treeinfo）-> 设置 ISO_SHORT(OL/RHEL) ISO_VER(如 10.2) ISO_MAJOR(如 10)
iso_release() {
  local ti
  ti=$(bsdtar -xOf "$ISO" .treeinfo 2>/dev/null || isoinfo -R -x /.treeinfo -i "$ISO" 2>/dev/null) || true
  ISO_SHORT=$(awk -F' *= *' '/^\[release\]/{f=1;next} /^\[/{f=0} f&&$1=="short"{print $2}' <<<"$ti")
  ISO_VER=$(awk -F' *= *' '/^\[release\]/{f=1;next} /^\[/{f=0} f&&$1=="version"{print $2}' <<<"$ti")
  ISO_VER=$(cut -d. -f1,2 <<<"$ISO_VER")
  ISO_MAJOR=${ISO_VER%%.*}
  [[ -n $ISO_MAJOR ]] || die "无法从 $ISO 读取 .treeinfo 的版本（需要 bsdtar 或 isoinfo）"
}

# 实际要装的预装包：OL10 没有 oracle-database-preinstall-19c，自动换成 oracle-ai-database-preinstall-26ai
preinstall_pkg() {
  [[ -n ${ISO_MAJOR:-} ]] || iso_release
  if [[ $PREINSTALL_PKG == oracle-database-preinstall-19c && $ISO_MAJOR -ge 10 ]]; then
    echo oracle-ai-database-preinstall-26ai
  else
    echo "$PREINSTALL_PKG"
  fi
}
