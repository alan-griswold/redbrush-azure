#!/usr/bin/env bash
# Phase 2: Redbrush storage.
# Storage account (ZRS, no keys), projects container, shared file share,
# data protection, lifecycle rule, all-staff group, data-plane roles.
#
# Run in Azure Cloud Shell (bash), signed in as an Owner of mg-redbrush who is
# also a Global Administrator. Safe to re-run: existing items are updated.

set -euo pipefail

SA="stdataprodscus01"
RG="rg-data-prod-scus-01"
LOC="southcentralus"
D=$(az rest --method GET --url https://graph.microsoft.com/v1.0/domains \
      --query "value[?isDefault].id | [0]" -o tsv)        # tenant domain

# --- 1. All-staff group -------------------------------------------------
# Dynamic rules can't read employeeType, so staff are marked in
# extensionAttribute1 instead. Admin, emergency and auditor accounts are never
# marked, so they stay out.
for u in jordan.reyes priya.patel sam.ortiz dana.brooks; do
  az rest --method PATCH --url "https://graph.microsoft.com/v1.0/users/$u@$D" \
    --body '{"onPremisesExtensionAttributes":{"extensionAttribute1":"Employee"}}' \
    && echo "marked $u as Employee"
done

if ! az ad group show --group grp-all-staff -o none 2>/dev/null; then
  az rest --method POST --url https://graph.microsoft.com/v1.0/groups --body '{
    "displayName": "grp-all-staff", "mailNickname": "grp-all-staff",
    "description": "All Redbrush employees: read project files, use the shared drive",
    "mailEnabled": false, "securityEnabled": true,
    "groupTypes": ["DynamicMembership"],
    "membershipRule": "(user.extensionAttribute1 -eq \"Employee\")",
    "membershipRuleProcessingState": "On" }' -o none && echo "created grp-all-staff"
fi

# --- 2. Storage account -------------------------------------------------
az provider register -n Microsoft.Storage --wait

# Name must be unique across all of Azure.
az storage account check-name -n "$SA" --query "{available:nameAvailable, reason:reason}" -o table

az storage account create -n "$SA" -g "$RG" -l "$LOC" \
  --sku Standard_ZRS --kind StorageV2 --access-tier Hot \
  --min-tls-version TLS1_2 --https-only true \
  --allow-blob-public-access false \
  --allow-shared-key-access false \
  -o none && echo "created $SA (ZRS, keys off, TLS 1.2, no anonymous access)"
SA_ID=$(az storage account show -n "$SA" -g "$RG" --query id -o tsv)

# --- 3. Data protection -------------------------------------------------
az storage account blob-service-properties update -n "$SA" -g "$RG" \
  --enable-delete-retention true --delete-retention-days 14 \
  --enable-container-delete-retention true --container-delete-retention-days 14 \
  --enable-versioning true \
  --enable-last-access-tracking true \
  -o none && echo "blob: soft delete 14d, container soft delete 14d, versioning, last-access tracking"

az storage account file-service-properties update -n "$SA" -g "$RG" \
  --enable-delete-retention true --delete-retention-days 14 \
  -o none && echo "files: share soft delete 14d"

# --- 4. Container and file share ----------------------------------------
# The *-rm commands use the management plane, so they work with keys off.
az storage container-rm create --storage-account "$SA" -g "$RG" -n projects \
  --public-access off -o none && echo "created container: projects"
az storage share-rm create --storage-account "$SA" -g "$RG" -n shared \
  --quota 100 -o none && echo "created file share: shared (100 GiB quota)"

# --- 5. Lifecycle rule --------------------------------------------------
# Project files not accessed for 30 days move to Cold.
cat > lifecycle.json <<'EOF'
{
  "rules": [
    {
      "enabled": true,
      "name": "projects-cold-after-30d",
      "type": "Lifecycle",
      "definition": {
        "filters": { "blobTypes": ["blockBlob"], "prefixMatch": ["projects/"] },
        "actions": {
          "baseBlob": { "tierToCold": { "daysAfterLastAccessTimeGreaterThan": 30 } }
        }
      }
    }
  ]
}
EOF
az storage account management-policy create --account-name "$SA" -g "$RG" \
  --policy @lifecycle.json -o none && echo "lifecycle rule: projects -> Cold after 30 days unaccessed"
rm lifecycle.json

# --- 6. Data-plane roles ------------------------------------------------
gid() { az ad group show --group "$1" --query id -o tsv; }
CONTAINER="$SA_ID/blobServices/default/containers/projects"

az role assignment create --assignee-object-id "$(gid grp-eng)" --assignee-principal-type Group \
  --role "Storage Blob Data Contributor" --scope "$CONTAINER" -o none \
  && echo "grp-eng -> Storage Blob Data Contributor @ projects"
az role assignment create --assignee-object-id "$(gid grp-all-staff)" --assignee-principal-type Group \
  --role "Storage Blob Data Reader" --scope "$CONTAINER" -o none \
  && echo "grp-all-staff -> Storage Blob Data Reader @ projects"

# Shared drive through the portal (no keys): file data role for all staff.
# Account scope is fine while this is the only share.
az role assignment create --assignee-object-id "$(gid grp-all-staff)" --assignee-principal-type Group \
  --role "Storage File Data Privileged Contributor" --scope "$SA_ID" -o none \
  && echo "grp-all-staff -> Storage File Data Privileged Contributor @ $SA"

# Owner can't read blobs. Give the person running this temporary data access
# for testing; remove it when Phase 2 testing is done.
ME=$(az ad signed-in-user show --query id -o tsv)
az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
  --role "Storage Blob Data Contributor" --scope "$CONTAINER" -o none \
  && echo "you -> Storage Blob Data Contributor @ projects (temporary, for testing)"

# --- Checks -------------------------------------------------------------
echo; echo "== Account settings"
az storage account show -n "$SA" -g "$RG" --query "{sku:sku.name, tls:minimumTlsVersion, sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess, httpsOnly:enableHttpsTrafficOnly}" -o table
echo; echo "== Blob data protection"
az storage account blob-service-properties show -n "$SA" -g "$RG" --query "{softDeleteDays:deleteRetentionPolicy.days, containerSoftDeleteDays:containerDeleteRetentionPolicy.days, versioning:isVersioningEnabled, lastAccess:lastAccessTimeTrackingPolicy.enable}" -o table
echo; echo "== Containers and shares"
az storage container-rm list --storage-account "$SA" -g "$RG" --query "[].name" -o tsv
az storage share-rm list --storage-account "$SA" -g "$RG" --query "[].name" -o tsv
echo; echo "== grp-all-staff members (may take a few minutes to fill)"
az ad group member list --group grp-all-staff --query "[].displayName" -o tsv
