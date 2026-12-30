# Redbrush Systems: Azure Migration Project

## Scenario
Redbrush Systems is a fictional 50-person defense subcontractor moving to Azure. I'm its only admin. Every phase builds on the same environment.

## Final deliverable
A public GitHub repo that can rebuild the whole environment from code, with:
- An architecture diagram
- A decision log (`docs/decisions.md`)
- A disaster recovery report from a real failover drill
- A short demo

## Phases

| # | Phase | Course | Must ship | Stretch |
|---|---|---|---|---|
| 0 | Setup | Sections 1–3 | Repo and folder structure, naming and tagging standard, regions chosen, budget alerts to phone | — |
| 1 | Identity and governance | Sections 4–7 | Users, groups, guest contractor, RBAC including a custom role, Policy (tags, regions, VM sizes), lock. Role table, access diagram, allowed/denied tests | Administrative units, bulk user import |
| 2 | Storage | Sections 8–9 | Storage account, container and file share, RBAC access, contractor SAS, soft delete, versioning, snapshots, lifecycle rule. Data protection write-up | Object replication, stored access policies |
| 3 | Compute | Next sections | VMs and disks, App Service, one container, first Bicep files. App running, then rebuilt from code | Scale set, deployment slots |
| 4 | Networking | Later | Hub-and-spoke, NSGs, Bastion, private endpoint, storage closed to public access. Network diagram, troubleshooting write-up | Route tables, load balancer, private DNS details |
| 5 | Monitoring and recovery | Later | Log Analytics, KQL queries, alerts, VM backup and restore. Incident report | Site Recovery failover drill |
| 6 | Capstone | After course | Clean up Bicep, tear everything down, redeploy with one command, finish docs and demo | — |
| 7 | Honeypot and Sentinel | After AZ-104 | Isolated internet-facing honeypot feeding Microsoft Sentinel. Leads into SC-500 | — |

## How the phases connect
- **0 → 1:** Phase 1's policies enforce Phase 0's tags and regions.
- **1 → 2:** Phase 1's groups control who can reach the storage.
- **2 → 3:** The app stores its files in that storage.
- **3 → 4:** Compute starts on a basic network that I then redesign and lock down, including closing public access to storage. VMs can't move between VNets, so this forces a rebuild from Bicep.
- **4 → 5:** I monitor what I built, break it, and recover it.


## Cost guardrails
- Upgrade to pay-as-you-go **before** the credit expires, or everything gets disabled.
- After upgrading there is **no spending cap.** Budget alerts only warn.
- Policy allows only B-series VMs and my two regions.
- Auto-shutdown on every VM.
- Deploy, test, document, and delete in the same session.
- Check vCPU quota before Phase 3: `az vm list-usage --location <region> -o table`
- Never leave Bastion running (over $100 a month by itself).

## Repo security
- No passwords or keys in parameter files. `.gitignore` blocks secrets.
- Run gitleaks before every push.

