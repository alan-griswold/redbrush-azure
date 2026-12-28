#!/usr/bin/env bash
# Phase 0: Redbrush setup — management group, resource groups, cost alerts.
# Run in Azure Cloud Shell (bash). Expects to be signed in to the right subscription.
# Safe to re-run: existing items are updated, not duplicated.
# The budget itself was created in the portal (see the end of this file).

set -euo pipefail

O=$(az account show --query user.name -o tsv)   # signed-in user: owner tag and alert recipient
PRIMARY="southcentralus"
DR="northcentralus"
SUB_ID=$(az account show --query id -o tsv)

# --- Resource providers -------------------------------------------------
# New subscriptions must register a provider before using its services.
az provider register -n Microsoft.Management --wait
az provider register -n Microsoft.Insights --wait

# --- Management group ---------------------------------------------------
az account management-group create --name mg-redbrush --display-name "Redbrush Systems" -o none
az account management-group subscription add --name mg-redbrush --subscription "$SUB_ID"

# --- Resource groups ----------------------------------------------------
# A resource group's region can't change after creation, so the region
# must match the name's region code (scus / ncus).
az group create -n rg-shared-prod-scus-01 -l $PRIMARY --tags env=prod owner=$O cost-center=cc-shared -o table
az group create -n rg-net-prod-scus-01    -l $PRIMARY --tags env=prod owner=$O cost-center=cc-it     -o table
az group create -n rg-data-prod-scus-01   -l $PRIMARY --tags env=prod owner=$O cost-center=cc-shared -o table
az group create -n rg-app-prod-scus-01    -l $PRIMARY --tags env=prod owner=$O cost-center=cc-eng    -o table
az group create -n rg-app-dev-scus-01     -l $PRIMARY --tags env=dev  owner=$O cost-center=cc-eng    -o table
az group create -n rg-mon-prod-scus-01    -l $PRIMARY --tags env=prod owner=$O cost-center=cc-it     -o table
az group create -n rg-dr-prod-ncus-01     -l $DR      --tags env=prod owner=$O cost-center=cc-it     -o table

# --- Action group (cost alerts) -----------------------------------------
az monitor action-group create -g rg-shared-prod-scus-01 -n ag-cost-alerts --short-name CostAlerts \
  --action email notify-email $O \
  --action azureapppush notify-push $O \
  --tags env=prod owner=$O cost-center=cc-shared -o table

# --- Checks -------------------------------------------------------------
az account management-group show --name mg-redbrush --expand -o table
az group list --query "[].{Name:name, Location:location, Env:tags.env, CC:tags.\"cost-center\"}" -o table

# --- Budget (done in the portal) ----------------------------------------
# Cost Management > Budgets > Scope: Azure subscription 1 > Add
#   Name: budget-redbrush-monthly   Reset: monthly   Amount: $50
#   Alerts: actual 20% / 50% / 100%, forecasted 100%
#   Action group: ag-cost-alerts
# Must be scoped to the subscription: billing-account budgets can only email.
# for CLI az has no clean budget command that supports action groups, so this
# calls the Azure Resource Manager API directly with az rest.
AG_ID=$(az monitor action-group show -g rg-shared-prod-scus-01 -n ag-cost-alerts --query id -o tsv)
START=$(date -u +%Y-%m-01)T00:00:00Z   # budgets must start on the 1st of a month

cat > budget.json <<EOF
{
  "properties": {
    "category": "Cost",
    "amount": 50,
    "timeGrain": "Monthly",
    "timePeriod": { "startDate": "$START" },
    "notifications": {
      "actual_20":    { "enabled": true, "operator": "GreaterThan", "threshold": 20,  "thresholdType": "Actual",     "contactGroups": ["$AG_ID"] },
      "actual_50":    { "enabled": true, "operator": "GreaterThan", "threshold": 50,  "thresholdType": "Actual",     "contactGroups": ["$AG_ID"] },
      "actual_100":   { "enabled": true, "operator": "GreaterThan", "threshold": 100, "thresholdType": "Actual",     "contactGroups": ["$AG_ID"] },
      "forecast_100": { "enabled": true, "operator": "GreaterThan", "threshold": 100, "thresholdType": "Forecasted", "contactGroups": ["$AG_ID"] }
    }
  }
}
EOF

az rest --method PUT \
  --url "https://management.azure.com/subscriptions/$SUB_ID/providers/Microsoft.Consumption/budgets/budget-redbrush-monthly?api-version=2023-05-01" \
  --body @budget.json -o none
rm budget.json
echo "budget-redbrush-monthly created/updated"

# --- Checks -------------------------------------------------------------
az account management-group show --name mg-redbrush --expand -o table
az group list --query "[].{Name:name, Location:location, Env:tags.env, CC:tags.\"cost-center\"}" -o table
az consumption budget show --budget-name budget-redbrush-monthly \
  --query "{Name:name, Amount:amount, Grain:timeGrain}" -o table
