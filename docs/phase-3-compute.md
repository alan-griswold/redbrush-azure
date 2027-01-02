# Phase 3: Compute

Part 1 covers the Tracker VM. App Service, containers and Bicep follow in part 2.

## Part 1: Redbrush Tracker VM

### The workload
Redbrush Tracker is an old internal web app (web server plus a small database on one Linux server) that staff use to log hours against contracts and attach documents. It stores its database and attachments on its own disk, so it's **stateful**. About 50 staff use it during office hours; a nightly job reads the `projects` container to build a report. It's internal only. Its data is contract records, so losing it is serious, but an hour of downtime is acceptable. It moves to Azure as-is (lift and shift) until the document portal replaces it.

### Requirements
1. Move the server to Azure as a Linux VM with as few changes as possible.
2. Lowest cost that runs it, within the allowed-sizes policy and available capacity.
3. No public IP. Admins get in without exposing SSH to the internet.
4. SSH keys only, no passwords.
5. The server's data survives the VM being deleted and rebuilt.
6. It reads `projects` without any stored credentials.
7. It shuts down every evening automatically.
8. Fixed capacity, no autoscaling.

### Design

| Decision | Choice | Why |
|---|---|---|
| VM | `vm-tracker-prod-scus-01` in `rg-app-prod-scus-01` | Temporary app compute; rebuildable from the script |
| Size | `Standard_B2pls_v2` (2 vCPU, 4 GB, ARM) | Cheapest available size with enough memory for a web app and database. Only ARM B sizes had capacity in South Central US, so they were added to the allowed-sizes policy |
| Image | Ubuntu 22.04 LTS ARM64 | Long-term support; ARM to match the size. Security type Standard (Trusted Launch doesn't support ARM64) |
| OS disk | Standard SSD LRS, deleted with the VM | Rebuildable, so the cheapest reasonable option |
| Data disk | `disk-tracker-data-prod-scus-01`: 32 GB Standard SSD **ZRS**, **detached** on VM delete, in **`rg-data-prod-scus-01`** | Contract records survive VM rebuilds and a datacenter failure. Lives in the kept, locked resource group, so deleting app compute can't take it |
| Network | `vnet-app-prod-scus-01` (10.1.0.0/16), `snet-vm` (10.1.1.0/24), NSG `nsg-snet-vm-prod-scus-01`, in `rg-net-prod-scus-01`. No public IP | Matches the architecture's app spoke. Phase 4 adds the hub and peering |
| Outbound internet | NAT gateway `ng-prod-scus-01` with `pip-ng-prod-scus-01` | New subnets are private by default, so the VM couldn't install packages or reach storage. NAT gives outbound-only access; unsolicited inbound traffic has no matching connection and is dropped |
| Admin access until Phase 4 | Run Command | Runs scripts on the VM through Azure with no network path. Bastion comes in Phase 4 |
| Authentication | SSH key only; password login disabled | Requirement 4. Private key stays off the repo |
| Identity | System-assigned managed identity → Storage Blob Data Reader @ `projects` | The VM gets tokens from Azure's metadata service as itself; nothing stored to steal |
| Auto-shutdown | 19:00 Central | A deallocated VM doesn't bill for compute; disks still bill |
| Availability and scaling | One VM, no zone, fixed capacity | Downtime is acceptable and demand is predictable. Autoscaling suits public-facing, spiky workloads and needs stateless instances |
| Redundancy vs. backup | ZRS now; daily Azure Backup in Phase 5 | Redundancy copies mistakes instantly. Only backup recovers from deletion, corruption or ransomware |

### Build
[`scripts/phase3-vm.sh`](../scripts/phase3-vm.sh). Safe to re-run: it checks for the VM, disk and role assignment before creating them, and formats the data disk **only if it has no filesystem**, so a rebuilt VM keeps the existing data.

Day-to-day:
```bash
az vm deallocate -g rg-app-prod-scus-01 -n vm-tracker-prod-scus-01   # stop compute billing
az vm start      -g rg-app-prod-scus-01 -n vm-tracker-prod-scus-01
```

### Checks

| Check | Expected | Result |
|---|---|---|
| Size / power / IPs | B2pls_v2 / running / private only | ✅ `10.1.1.4`, no public IP |
| Disks | OS LRS delete; data ZRS detach, attached | ✅ |
| Data disk mounted | `/data`, 32 GB | ✅ |
| Outbound through NAT | Packages install | ✅ |
| App | nginx serves page from `/data/www` | ✅ |

### Tests

| Test | Requirement | Expected | Result |
|---|---|---|---|
| VM gets a token and lists `projects` as itself | 6 | Token issued, HTTP 200 | ✅ (container was empty) |
| Write a row to the database on `/data` | Setup for 5 | `1\|Priya\|ALPHA-01\|6.5` | ✅ |
| Delete the VM | 5 | Data disk `Unattached`, OS disk gone | ✅ (network interface was left behind) |
| Rebuild from the script, read the row | 5 | "existing filesystem found", row intact | ✅ |

### Resources created

| Name | Type | Resource group |
|---|---|---|
| `vm-tracker-prod-scus-01` | Virtual machine | `rg-app-prod-scus-01` |
| `disk-tracker-data-prod-scus-01` | Managed disk (ZRS) | `rg-data-prod-scus-01` |
| `vnet-app-prod-scus-01` / `snet-vm` | Virtual network / subnet | `rg-net-prod-scus-01` |
| `nsg-snet-vm-prod-scus-01` | Network security group | `rg-net-prod-scus-01` |
| `ng-prod-scus-01`, `pip-ng-prod-scus-01` | NAT gateway, public IP | `rg-net-prod-scus-01` |
| Storage Blob Data Reader for the VM identity | Role assignment | `projects` container |

### Known gaps and follow-ups
- **Orphaned role assignment:** the rebuilt VM got a new system-assigned identity, leaving the old identity's assignment on `projects` pointing at nothing. Harmless; cleaning it up needs the `rg-data` lock removed first. A **user-assigned identity** would survive rebuilds and avoid this.
- **NAT gateway bills hourly** whether used or not. Delete it when idle after the credit period.
- **Outbound isn't filtered.** NAT allows any destination; restricting it would need NSG outbound rules or Azure Firewall (out of budget). Accepted risk.
- **Backup** of the data disk: Phase 5.
- **Bastion** for SSH access: Phase 4.

### What I learned
- **Stateful apps don't autoscale as-is.** Files on a VM's own disk disappear when an instance is removed; state has to move to shared storage first.
- **New subnets have no internet access by default.** A VM without a public IP needs an explicit exit such as a NAT gateway.
- **NAT isn't an open port.** Replies to connections the VM started match the gateway's connection table; unsolicited traffic has no match and is dropped.
- **Stopped isn't deallocated.** Shutting down inside Linux keeps compute billing; deallocating releases the hardware.
- **Delete settings matter for every part of a VM.** The data disk detached as designed, but the network interface defaulted to "detach" and was left behind; the script now deletes it with the VM.
- **Run Command scripts run in `sh` (dash), not bash,** so bash-only syntax fails with "Bad substitution."
- **A quiet command hides what happened.** Printing the token length and HTTP status showed access worked and the container was simply empty.
- **Deleting a VM deletes its system-assigned identity but not the identity's role assignments.**
- **Redundancy isn't backup.** Synchronized copies replicate deletions and corruption; only point-in-time backups undo them.
