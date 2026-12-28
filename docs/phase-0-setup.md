# Phase 0: Setup
 
## Requirements
- [x] Public repo with README, `docs/`, `infra/`, `scripts/`, `.gitignore`, decision log
- [x] Naming standard documented
- [x] Tagging standard documented
- [x] Primary and disaster recovery regions chosen and recorded (ADR-001)
- [x] Management group `mg-redbrush` created, subscription moved under it
- [x] Resource groups created in the correct regions with required tags
- [x] Monthly budget with alerts at $10, $25, $50 (actual) and one forecast alert
- [x] Action group configured for email and Azure mobile app push
- [x] Tools installed: Azure CLI, Bicep, VS Code Bicep extension, gitleaks
- [x] Credit expiry date confirmed
 
## Acceptance tests
- [x] Repo is public and the README explains the project
- [ ] **Blocked:** action group test reaches email and phone (see below)
- [x] `gitleaks git` scans all commits and finds no leaks
 
### Blocked: alert delivery
The portal's action group Test fails with no error message, and a test activity log alert did not arrive. Fixed so far:
- Registered the missing `Microsoft.Insights` and `Microsoft.AlertsManagement` resource providers
- Replaced an invalid email address (`live.com#...` prefix) on the email notification and re-verified it
 
Retry before Phase 3. Until confirmed, check Cost Management → Cost analysis manually every few days.
 
## Resources created
 
| Name | Type | Notes |
|---|---|---|
| `mg-redbrush` | Management group | Holds the subscription; Phase 1 policies assigned here |
| `rg-shared-prod-scus-01` | Resource group | Shared services (kept) |
| `rg-net-prod-scus-01` | Resource group | Networking (Phase 4) |
| `rg-data-prod-scus-01` | Resource group | Storage (Phase 2) |
| `rg-app-prod-scus-01` | Resource group | App workloads (temporary) |
| `rg-app-dev-scus-01` | Resource group | Sandbox, `env=dev` |
| `rg-mon-prod-scus-01` | Resource group | Monitoring and backup (Phase 5) |
| `rg-dr-prod-ncus-01` | Resource group | Disaster recovery, North Central US |
| `ag-cost-alerts` | Action group | Email and mobile push, Global |
| `budget-redbrush-monthly` | Budget | $50/month, subscription scope, alerts at 20/50/100% actual and 100% forecast |
 
All of it is reproducible with [`scripts/phase0-setup.sh`](../scripts/phase0-setup.sh).
 
## What I learned
- **A resource group's region can't be changed.** I created one in East US by accident (the portal's default) and had to delete and recreate it in South Central US. This is exactly what Phase 1's allowed-locations policy will prevent.
- **New subscriptions must register resource providers** before using a service. Several of my errors came from unregistered providers, and the error messages didn't always say so.
- **Budget scope matters.** Budgets scoped to the billing account can only send email; scoping to the subscription is what lets a budget trigger an action group.
- **Check variables before using them.** A variable built from `az account show` contained a hidden `live.com#` prefix, which put an invalid email on the action group. `echo` it first.
- **Pasting many commands at once hides failures.** An alert rule failed to create in the middle of a pasted block and I didn't notice until later. Check each step worked.
 
