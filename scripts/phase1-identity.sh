#!/usr/bin/env bash
# Phase 1: Redbrush identity and governance.
# Users, groups, custom role, RBAC, guest contractor, policies, locks.
#
# Run in Azure Cloud Shell (bash) from the repo root, signed in as an Owner of
# mg-redbrush who is also a Global Administrator.
#   CONTRACTOR_EMAIL=someone@example.com bash scripts/phase1-identity.sh
#
# Steps marked [PORTAL] can't be done reliably from the CLI (they need
# privileged-role permissions the CLI sign-in doesn't carry). Do them in the
# portal as a Global Administrator, then re-run the checks at the end.

set -euo pipefail

GUEST="${CONTRACTOR_EMAIL:?Set CONTRACTOR_EMAIL to the contractor email address}"
D=$(az rest --method GET --url https://graph.microsoft.com/v1.0/domains \
      --query "value[?isDefault].id | [0]" -o tsv)        # tenant domain
SUB="/subscriptions/$(az account show --query id -o tsv)"
MG="/providers/Microsoft.Management/managementGroups/mg-redbrush"
echo "Tenant domain: $D"

# --- Users --------------------------------------------------------------
# Temporary passwords are printed once and never stored. Users must change
# them at first sign-in. Department drives dynamic group membership.
mkuser() {   # mkuser <username> "<display name>" "<department>" "<job title>"
  local upn="$1@$D" pw="Rb-$(openssl rand -base64 12)1"
  az ad user create --display-name "$2" --user-principal-name "$upn" \
    --password "$pw" --force-change-password-next-sign-in true -o none &&
  az rest --method PATCH --url "https://graph.microsoft.com/v1.0/users/$upn" \
    --body "{\"department\":\"$3\",\"jobTitle\":\"$4\",\"usageLocation\":\"US\"}" &&
  echo "$upn   $pw"
}

mkuser jordan.reyes   "Jordan Reyes"    "IT"          "Systems Administrator"
mkuser priya.patel    "Priya Patel"     "Engineering" "Software Engineer"
mkuser sam.ortiz      "Sam Ortiz"       "Engineering" "DevOps Engineer"
mkuser dana.brooks    "Dana Brooks"     "Finance"     "Financial Analyst"
mkuser audit.reviewer "Audit Reviewer"  "Audit"       "External Auditor"
mkuser breakglass     "Emergency Admin" "IT"          "Break-glass account"

# [PORTAL] Emergency Admin -> Assigned roles -> Global Administrator (direct,
#          no groups). Replace its password with a long one stored offline.

# --- Groups -------------------------------------------------------------
mkgroup() {   # mkgroup <name> <description>   (assigned, not role-assignable)
  az rest --method POST --url https://graph.microsoft.com/v1.0/groups --body "{
    \"displayName\": \"$1\", \"mailNickname\": \"$1\", \"description\": \"$2\",
    \"mailEnabled\": false, \"securityEnabled\": true }" -o none &&
  echo "created $1"
}

mkdyngroup() {   # mkdyngroup <name> <description> <department>
  az rest --method POST --url https://graph.microsoft.com/v1.0/groups --body "{
    \"displayName\": \"$1\", \"mailNickname\": \"$1\", \"description\": \"$2\",
    \"mailEnabled\": false, \"securityEnabled\": true,
    \"groupTypes\": [\"DynamicMembership\"],
    \"membershipRule\": \"(user.department -eq \\\"$3\\\")\",
    \"membershipRuleProcessingState\": \"On\" }" -o none &&
  echo "created $1 (dynamic: department = $3)"
}

mkgroup    grp-contractors "Contractors: read-only on the dev sandbox"
mkdyngroup grp-eng         "Engineering: owns the app environments" Engineering
mkdyngroup grp-fin         "Finance: cost visibility"               Finance

# [PORTAL] Role-assignable groups (Entra ID -> Groups -> New group,
#          "Microsoft Entra roles can be assigned to the group" = Yes, Assigned):
#            grp-it        "IT admins: infrastructure operators and user support"
#            grp-auditors  "External auditors: read-only everywhere"
# [PORTAL] Members: grp-it <- Jordan Reyes; grp-auditors <- Audit Reviewer.
#          Role-assignable group membership is protected and needs a
#          Global Administrator.
# [PORTAL] Entra ID -> Roles and administrators:
#            User Administrator -> grp-it
#            Global Reader      -> grp-auditors

# --- Contractor (guest) -------------------------------------------------
az rest --method POST --url https://graph.microsoft.com/v1.0/invitations --body "{
  \"invitedUserEmailAddress\": \"$GUEST\",
  \"invitedUserDisplayName\": \"Contractor\",
  \"inviteRedirectUrl\": \"https://portal.azure.com\",
  \"sendInvitationMessage\": true }" --query "status" -o tsv
GUEST_ID=$(az ad user list --filter "mail eq '$GUEST'" --query "[0].id" -o tsv)
az ad group member add --group grp-contractors --member-id "$GUEST_ID" && echo "contractor added to grp-contractors"

# --- Custom role --------------------------------------------------------
# Contributor minus delete. Also blocks Microsoft.Authorization writes so IT
# can't grant itself more access or remove locks.
az role definition create --role-definition @infra/roles/operator-no-delete.json -o none && echo "custom role created"
echo "Waiting 60s for the custom role to propagate..."; sleep 60

# --- Azure RBAC ---------------------------------------------------------
gid() { az ad group show --group "$1" --query id -o tsv; }
assign() {   # assign <group> <role> <scope>
  az role assignment create --assignee-object-id "$(gid "$1")" --assignee-principal-type Group \
    --role "$2" --scope "$3" -o none && echo "$1 -> $2 @ ${3##*/}"
}

assign grp-it          "Redbrush Operator (No Delete)" "$SUB"
assign grp-eng         "Contributor"                   "$SUB/resourceGroups/rg-app-prod-scus-01"
assign grp-eng         "Contributor"                   "$SUB/resourceGroups/rg-app-dev-scus-01"
assign grp-fin         "Cost Management Reader"        "$SUB"
assign grp-auditors    "Reader"                        "$MG"
assign grp-contractors "Reader"                        "$SUB/resourceGroups/rg-app-dev-scus-01"

# --- Self-service password reset ----------------------------------------
# [PORTAL] Entra ID -> Password reset:
#            Properties: enabled for All
#            Authentication methods: 1 required; Email + Mobile app notification
#            Registration: require users to register at sign-in
#          Needs Entra ID P1 or higher (P2 trial in use).

# --- Policies (assigned at mg-redbrush) ---------------------------------
pid() { az policy definition list --query "[?displayName=='$1'].name | [0]" -o tsv; }

# Resource groups must carry all three tags (Deny)
for t in env owner cost-center; do
  az policy assignment create --name "req-tag-$t" --display-name "Require $t tag on resource groups" \
    --scope "$MG" --policy "$(pid 'Require a tag on resource groups')" \
    --params "{\"tagName\":{\"value\":\"$t\"}}" -o none && echo "req-tag-$t assigned"
done

# Resources inherit missing tags from their resource group (Modify).
# Needs a managed identity allowed to edit resources.
for t in env owner cost-center; do
  az policy assignment create --name "inherit-tag-$t" --display-name "Inherit $t tag from resource group" \
    --scope "$MG" --policy "$(pid 'Inherit a tag from the resource group if missing')" \
    --params "{\"tagName\":{\"value\":\"$t\"}}" \
    --mi-system-assigned --location southcentralus --role Contributor --identity-scope "$MG" \
    -o none && echo "inherit-tag-$t assigned"
done

# Only the primary and DR regions (Deny). Global resources are exempt.
LOCS='{"listOfAllowedLocations":{"value":["southcentralus","northcentralus"]}}'
az policy assignment create --name allowed-locations --display-name "Allowed locations" \
  --scope "$MG" --policy "$(pid 'Allowed locations')" --params "$LOCS" -o none && echo "allowed-locations assigned"
az policy assignment create --name allowed-locations-rg --display-name "Allowed locations for resource groups" \
  --scope "$MG" --policy "$(pid 'Allowed locations for resource groups')" --params "$LOCS" -o none && echo "allowed-locations-rg assigned"

# Small VM sizes only (Deny). Note: only ARM-based B sizes (Bps v2) had
# capacity in South Central US for this subscription; add the one chosen
# in Phase 3 to this list.
az policy assignment create --name allowed-vm-skus --display-name "Allowed VM sizes: B-series" \
  --scope "$MG" --policy "$(pid 'Allowed virtual machine size SKUs')" \
  --params '{"listOfAllowedSKUs":{"value":["Standard_B1s","Standard_B1ms","Standard_B2s","Standard_B2ms","Standard_B2ats_v2","Standard_B2als_v2"]}}' \
  -o none && echo "allowed-vm-skus assigned"

# --- Locks on kept resource groups --------------------------------------
for rg in rg-shared-prod-scus-01 rg-data-prod-scus-01 rg-mon-prod-scus-01; do
  az lock create -n lock-no-delete -t CanNotDelete -g "$rg" \
    --notes "Kept resource group: holds data, logs or shared services" -o none && echo "locked $rg"
done

# --- Checks -------------------------------------------------------------
echo; echo "== Group members"
for g in grp-it grp-eng grp-fin grp-auditors grp-contractors; do
  echo "-- $g"; az ad group member list --group "$g" --query "[].displayName" -o tsv
done
echo; echo "== Role assignments"
for g in grp-it grp-eng grp-fin grp-auditors grp-contractors; do
  echo "-- $g"; az role assignment list --assignee "$(gid "$g")" --all --query "[].{Role:roleDefinitionName, Scope:scope}" -o table
done
echo; echo "== Policies"; az policy assignment list --scope "$MG" --query "[].displayName" -o tsv
echo; echo "== Locks";    az lock list --query "[].{RG:resourceGroup, Level:level}" -o table
