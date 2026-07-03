#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.ini"

if [ ! -r "$CONFIG_FILE" ]; then
  echo "ERROR: cannot read $CONFIG_FILE"
  exit 1
fi

source "$CONFIG_FILE"

require_config() {
  local name="$1"
  if [ -z "${!name:-}" ]; then
    echo "ERROR: $name is not set in $CONFIG_FILE"
    exit 1
  fi
}

for name in VM_BIN VM_DATA NODE1_NAME NODE2_NAME GROUP_NAME; do
  require_config "$name"
done

# Set up environment variables
export PATH="$VM_BIN:$PATH"
var_nodename1="$NODE1_NAME"
var_nodename2="$NODE2_NAME"
var_groupname="$GROUP_NAME"
var_vmdata="$VM_DATA"

# Attach storage for NODE1
VBoxManage storageattach "$var_nodename1" --storagectl SATA --port 1 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr01.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename1" --storagectl SATA --port 2 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr02.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename1" --storagectl SATA --port 3 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr03.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename1" --storagectl SATA --port 4 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data01.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename1" --storagectl SATA --port 5 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data02.vdi" --mtype shareable

# Attach storage for NODE2
VBoxManage storageattach "$var_nodename2" --storagectl SATA --port 1 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr01.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename2" --storagectl SATA --port 2 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr02.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename2" --storagectl SATA --port 3 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-ocr03.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename2" --storagectl SATA --port 4 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data01.vdi" --mtype shareable
VBoxManage storageattach "$var_nodename2" --storagectl SATA --port 5 --device 0 --type hdd --medium "$var_vmdata/$var_groupname/${var_groupname}_19c-rac-data02.vdi" --mtype shareable

# Start the virtual machines
VBoxManage startvm "$var_nodename1"
VBoxManage startvm "$var_nodename2"
