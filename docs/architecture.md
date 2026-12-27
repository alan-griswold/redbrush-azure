# Architecture

> Redbrush Systems is a fictional company. This document describes the target design. Each phase builds part of it, and sections are marked with the phase that builds them.

## The story
Redbrush is a 50-person defense subcontractor moving to Azure. It runs two internal apps:

- **A legacy file and app server**, moved as-is to a Linux VM (lift and shift).
- **An internal document portal**, rebuilt on App Service, storing its files in Blob Storage.

Staff use a shared drive on Azure Files. Admins reach servers only through Bastion. Nothing has a public IP except Bastion.

## Regions

| Role | Region | Code |
|---|---|---|
| Primary | South Central US | `scus` |
| Disaster recovery | North Central US (paired region) | `ncus` |

Only these two regions (plus Global for services like action groups) are allowed by policy. See ADR-001.

## Hierarchy

```mermaid
graph TD
    root[Tenant Root Group] --> mg[mg-redbrush<br/>Redbrush Systems]
    mg --> sub[Azure subscription 1]
    sub --> shared[rg-shared-prod-scus-01]
    sub --> net[rg-net-prod-scus-01]
    sub --> data[rg-data-prod-scus-01]
    sub --> appp[rg-app-prod-scus-01]
    sub --> appd[rg-app-dev-scus-01]
    sub --> mon[rg-mon-prod-scus-01]
    sub --> dr[rg-dr-prod-ncus-01]
```

Policies and the auditor role are assigned at `mg-redbrush`, so everything below inherits them.

**Trade-off:** a real company would split platform services and apps into separate subscriptions under platform and landing-zone management groups. This project has one trial subscription, so environments are separated by resource group and the `env` tag instead.

## Resource groups

Rule: things that share an owner and are created and deleted together go in the same group.

| Resource group | Holds | Owner | Lifecycle | Lock |
|---|---|---|---|---|
| `rg-shared-prod-scus-01` | Action group, Key Vault | IT | Kept | Can't delete |
| `rg-net-prod-scus-01` | VNets, NSGs, private DNS zones; Bastion only while in use | IT | VNets kept, Bastion temporary | After Phase 4 |
| `rg-data-prod-scus-01` | Storage account, its private endpoint | IT (data access by group) | Kept | Can't delete |
| `rg-app-prod-scus-01` | VMs, App Service, container app | Engineering | Temporary, deleted nightly | None |
| `rg-app-dev-scus-01` | Experiments | Engineering; contractor read-only | Temporary | None |
| `rg-mon-prod-scus-01` | Log Analytics, alert rules, backup vault | IT | Kept | Can't delete |
| `rg-dr-prod-ncus-01` | Site Recovery vault, failover VNet | IT | Only during the drill | None |

Locks go only on groups that are kept. Temporary groups are deleted nightly to save credit, and a lock would block that.

## Access (Phase 1)

| Who | Role | Scope |
|---|---|---|
| IT admins | Custom "Operator, no delete" | Subscription |
| Engineering | Contributor | `rg-app-prod-scus-01`, `rg-app-dev-scus-01` |
| Auditors | Reader | `mg-redbrush` |
| Finance | Cost Management Reader | Subscription |
| Contractor (guest) | Reader | `rg-app-dev-scus-01` |
| Engineering | Storage Blob Data Contributor | Project container |
| Staff | Storage Blob Data Reader / file share access | Storage account |

## Governance (Phase 1)
Assigned at `mg-redbrush`:
- Resource groups must have `env`, `owner`, `cost-center`; resources inherit them.
- Allowed locations: South Central US, North Central US, Global.
- Allowed VM sizes: B-series only.

## Network (Phase 4)

```mermaid
graph LR
    subgraph hub[vnet-hub-prod-scus-01 · 10.0.0.0/16]
        bas[AzureBastionSubnet<br/>10.0.1.0/26]
        pep[snet-pep<br/>10.0.2.0/24<br/>private endpoints]
    end
    subgraph app[vnet-app-prod-scus-01 · 10.1.0.0/16]
        vm[snet-vm<br/>10.1.1.0/24]
        asv[snet-appsvc<br/>10.1.2.0/24]
    end
    hub <-->|peering| app
    pep -.->|private link| st[(Storage account)]
```

| VNet | Address space | Subnets |
|---|---|---|
| `vnet-hub-prod-scus-01` | 10.0.0.0/16 | `AzureBastionSubnet` 10.0.1.0/26, `snet-pep` 10.0.2.0/24 |
| `vnet-app-prod-scus-01` | 10.1.0.0/16 | `snet-vm` 10.1.1.0/24, `snet-appsvc` 10.1.2.0/24 |
| `vnet-dr-prod-ncus-01` | 10.10.0.0/16 | Mirrors the app spoke for failover |
| `vnet-honeypot` (Phase 7) | 10.99.0.0/16 | Isolated, never peered |

- Private endpoints live in the hub, so the app spoke reaches storage privately through the peering.
- **No Azure Firewall** (it costs hundreds per month). Without it, spokes can't reach each other through the hub because peering is not transitive. That's why shared private endpoints sit in the hub.
- No ranges overlap each other or common home networks (192.168.x.x).

## Monitoring and recovery (Phase 5)
- All resources send logs to the Log Analytics workspace in `rg-mon-prod-scus-01`.
- VM backups go to a vault in the primary region.
- Site Recovery replicates the VM to North Central US. The Site Recovery vault lives in `rg-dr-prod-ncus-01`, because the vault must be in the region where the copy lands.

## Cost controls (Phase 0)
- Monthly budget `budget-redbrush-monthly`, scoped to the subscription: alerts at $10, $25, $50 actual and 100% forecast, sent to `ag-cost-alerts` (email and mobile push).
- Budgets scoped to the billing account can only send email, so the budget is scoped to the subscription to use the action group.
- Temporary resources are deployed, tested, and deleted in the same session.
