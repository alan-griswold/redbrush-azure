#!/usr/bin/env bash
# Phase 3 (part 1): Redbrush Tracker VM — lift and shift of the legacy app server.
# Linux ARM VM, no public IP, SSH keys only, data on a separate ZRS disk that
# survives VM rebuilds, managed identity for reading project files, nightly
# auto-shutdown.
#
# Run in Azure Cloud Shell (bash) as a FILE:   bash phase3-vm.sh
# Signed in as an Owner of mg-redbrush. Safe to re-run.

set -euo pipefail

LOC="southcentralus"
MG="/providers/Microsoft.Management/managementGroups/mg-redbrush"
RG_APP="rg-app-prod-scus-01"
RG_NET="rg-net-prod-scus-01"
RG_DATA="rg-data-prod-scus-01"
VM="vm-tracker-prod-scus-01"
DISK="disk-tracker-data-prod-scus-01"
VNET="vnet-app-prod-scus-01"
SUBNET="snet-vm"
NSG="nsg-snet-vm-prod-scus-01"
SIZE="Standard_B2pls_v2"
IMAGE="Canonical:0001-com-ubuntu-server-jammy:22_04-lts-arm64:latest"
SA="stdataprodscus01"

az provider register -n Microsoft.Compute --wait
az provider register -n Microsoft.Network --wait

# --- 1. Allow the ARM size in policy ------------------------------------
# Only ARM-based B sizes (Bps v2) have capacity in South Central US for this
# subscription, so add them to the allowed list. Policy changes can take a
# while to apply: if the VM create is denied for size, wait and re-run.
az policy assignment update --name allowed-vm-skus --scope "$MG" \
  --params '{"listOfAllowedSKUs":{"value":["Standard_B1s","Standard_B1ms","Standard_B2s","Standard_B2ms","Standard_B2ats_v2","Standard_B2als_v2","Standard_B2pts_v2","Standard_B2pls_v2","Standard_B2ps_v2"]}}' \
  -o none && echo "allowed-vm-skus: added Bps v2 sizes"

echo "== vCPU quota for this size family"
az vm list-usage -l "$LOC" --query "[?contains(name.value,'Bpsv2') || name.value=='cores'].{Name:localName, Used:currentValue, Limit:limit}" -o table

# --- 2. Network (basic for now; Phase 4 adds the hub and Bastion) --------
az network nsg create -g "$RG_NET" -n "$NSG" -l "$LOC" -o none && echo "created $NSG (default rules: no inbound from internet)"
az network vnet create -g "$RG_NET" -n "$VNET" -l "$LOC" --address-prefixes 10.1.0.0/16 \
  --subnet-name "$SUBNET" --subnet-prefixes 10.1.1.0/24 -o none && echo "created $VNET / $SUBNET"
az network vnet subnet update -g "$RG_NET" --vnet-name "$VNET" -n "$SUBNET" --network-security-group "$NSG" -o none \
  && echo "attached $NSG to $SUBNET"
# Outbound internet through a NAT gateway: new subnets are private by default
# (no default outbound access), so a VM without a public IP can't reach
# package mirrors or the storage account's public endpoint. NAT gives
# outbound-only access; nothing can connect in. Bills hourly while it exists.
az network public-ip create -g "$RG_NET" -n pip-ng-prod-scus-01 -l "$LOC" \
  --sku Standard --allocation-method Static -o none && echo "created pip-ng-prod-scus-01"
az network nat gateway create -g "$RG_NET" -n ng-prod-scus-01 -l "$LOC" \
  --public-ip-addresses pip-ng-prod-scus-01 --idle-timeout 4 -o none && echo "created ng-prod-scus-01"
az network vnet subnet update -g "$RG_NET" --vnet-name "$VNET" -n "$SUBNET" --nat-gateway ng-prod-scus-01 -o none \
  && echo "attached NAT gateway to $SUBNET"
SUBNET_ID=$(az network vnet subnet show -g "$RG_NET" --vnet-name "$VNET" -n "$SUBNET" --query id -o tsv)

# --- 3. Data disk (kept company data: lives in rg-data, under its lock) --
if ! az disk show -g "$RG_DATA" -n "$DISK" -o none 2>/dev/null; then
  az disk create -g "$RG_DATA" -n "$DISK" -l "$LOC" --size-gb 32 --sku StandardSSD_ZRS -o none \
    && echo "created $DISK (32 GB, Standard SSD ZRS)"
fi
DISK_ID=$(az disk show -g "$RG_DATA" -n "$DISK" --query id -o tsv)

# --- 4. The VM -----------------------------------------------------------
# No public IP, no NIC-level NSG (the subnet NSG applies), SSH key only,
# system-assigned identity, OS disk deleted with the VM, data disk detached.
# security-type Standard: Trusted Launch doesn't support ARM64 VMs.
if ! az vm show -g "$RG_APP" -n "$VM" -o none 2>/dev/null; then
  az vm create -g "$RG_APP" -n "$VM" -l "$LOC" \
    --image "$IMAGE" --size "$SIZE" --security-type Standard \
    --subnet "$SUBNET_ID" --public-ip-address "" --nsg "" \
    --admin-username azureadmin --authentication-type ssh --generate-ssh-keys \
    --assign-identity "[system]" \
    --storage-sku StandardSSD_LRS --os-disk-delete-option Delete --nic-delete-option Delete \
    --attach-data-disks "$DISK_ID" --data-disk-delete-option Detach \
    -o none && echo "created $VM"
fi

# --- 5. Managed identity can read project files -------------------------
VM_PRINCIPAL=$(az vm show -g "$RG_APP" -n "$VM" --query identity.principalId -o tsv)
SA_ID=$(az storage account show -n "$SA" -g "$RG_DATA" --query id -o tsv)
PROJECTS="$SA_ID/blobServices/default/containers/projects"
if [ -z "$(az role assignment list --assignee "$VM_PRINCIPAL" --scope "$PROJECTS" --role "Storage Blob Data Reader" --query "[0].id" -o tsv)" ]; then
  az role assignment create --assignee-object-id "$VM_PRINCIPAL" --assignee-principal-type ServicePrincipal \
    --role "Storage Blob Data Reader" --scope "$PROJECTS" -o none \
    && echo "$VM identity -> Storage Blob Data Reader @ projects"
else
  echo "$VM identity already has Storage Blob Data Reader @ projects"
fi

# --- 6. Auto-shutdown at 7 p.m. Central (01:00 UTC) ---------------------
az vm auto-shutdown -g "$RG_APP" -n "$VM" --time 0100 -o none && echo "auto-shutdown: 19:00 Central"

# --- 7. Prepare the data disk inside the VM (Run Command, no network) ---
# Formats the disk ONLY if it has no filesystem yet, so a rebuilt VM reuses
# the existing data instead of wiping it. Mounts it at /data.
az vm run-command invoke -g "$RG_APP" -n "$VM" --command-id RunShellScript --query "value[0].message" -o tsv --scripts '
set -e
DEV=$(readlink -f /dev/disk/azure/scsi1/lun0)
if ! blkid "$DEV" >/dev/null 2>&1; then
  mkfs.ext4 -F "$DEV"
  echo "formatted new data disk $DEV"
else
  echo "existing filesystem found on $DEV, keeping data"
fi
mkdir -p /data
UUID=$(blkid -s UUID -o value "$DEV")
grep -q "$UUID" /etc/fstab || echo "UUID=$UUID /data ext4 defaults,nofail 0 2" >> /etc/fstab
mount -a
df -h /data
'

# --- 8. Stand-in for the Tracker app ------------------------------------
# The real app isn't available, so nginx serves a page stored on the data disk
# to stand in for "web app with its data on its own disk".
az vm run-command invoke -g "$RG_APP" -n "$VM" --command-id RunShellScript --query "value[0].message" -o tsv --scripts '
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -q && apt-get install -y -q nginx sqlite3
mkdir -p /data/www /data/db
[ -f /data/www/index.html ] || echo "<h1>Redbrush Tracker</h1><p>Served from the data disk.</p>" > /data/www/index.html
[ -f /data/db/tracker.db ] || sqlite3 /data/db/tracker.db "CREATE TABLE hours(id INTEGER PRIMARY KEY, person TEXT, contract TEXT, hours REAL);"
sed -i "s#root /var/www/html;#root /data/www;#" /etc/nginx/sites-available/default
systemctl restart nginx
curl -s localhost | head -1
'

# --- Checks -------------------------------------------------------------
echo; echo "== VM"
az vm show -g "$RG_APP" -n "$VM" -d --query "{size:hardwareProfile.vmSize, power:powerState, privateIp:privateIps, publicIp:publicIps, identity:identity.type}" -o table
echo; echo "== Disks"
az vm show -g "$RG_APP" -n "$VM" --query "{os:storageProfile.osDisk.managedDisk.storageAccountType, osDelete:storageProfile.osDisk.deleteOption, data:storageProfile.dataDisks[0].name, dataDelete:storageProfile.dataDisks[0].deleteOption}" -o table
az disk show -g "$RG_DATA" -n "$DISK" --query "{sku:sku.name, sizeGb:diskSizeGB, state:diskState}" -o table
