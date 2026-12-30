# Phase 1: Identity and governance
 
## Requirements
1. IT manages all Azure infrastructure but can't delete anything.
2. IT handles user support (passwords, users, groups) but can't grant admin roles.
3. Engineering fully controls the app environments and nothing else.
4. Finance sees costs for everything and nothing else.
5. The auditor reads everything, in Azure and in the directory, and changes nothing.
6. The contractor gets read-only access to the dev sandbox only.
7. Access goes to groups, never individuals. Engineering's group fills itself by department.
8. Staff can reset their own passwords.
9. An emergency admin account exists, separate from daily accounts.
10. Required tags, two allowed regions, B-series VMs only, kept resource groups can't be deleted.
 
## Design
 
### Groups
 
| Group | Membership | Role-assignable | Entra role | Azure RBAC |
|---|---|---|---|---|
| `grp-it` | Assigned | Yes | User Administrator | Redbrush Operator (No Delete) @ subscription |
| `grp-eng` | Dynamic: `department -eq "Engineering"` | No | — | Contributor @ `rg-app-prod`, `rg-app-dev` |
| `grp-fin` | Dynamic: `department -eq "Finance"` | No | — | Cost Management Reader @ subscription |
| `grp-auditors` | Assigned | Yes | Global Reader | Reader @ `mg-redbrush` |
| `grp-contractors` | Assigned (guest) | No | — | Reader @ `rg-app-dev` |
 
- Groups describe people and jobs; resource groups describe workloads. Role assignments connect them.
- IT is assigned, not dynamic: its access is powerful, and role-assignable groups can't be dynamic.
- The emergency account has Global Administrator assigned directly and belongs to no groups, so no group change can lock it out.
- Directory admin work uses an organizational account (`alan.admin@...onmicrosoft.com`). The personal account that created the tenant is external (`#EXT#`) and can't manage licenses.
 
### Custom role: Redbrush Operator (No Delete)
Contributor minus `*/delete`. Also excludes `Microsoft.Authorization` writes and deletes, so IT can't grant itself more access or remove locks. Definition: [`infra/roles/operator-no-delete.json`](../infra/roles/operator-no-delete.json).
 
### Policies (assigned at `mg-redbrush`)
 
| Policy | Effect | Why |
|---|---|---|
| Require `env`, `owner`, `cost-center` tags on resource groups | Deny | Makes tagging a deliberate step when creating a new area of work |
| Inherit those tags from the resource group | Modify | Tags every resource automatically; uses a managed identity |
| Allowed locations (resources and resource groups) | Deny | Keeps everything in South Central / North Central US |
| Allowed VM sizes: B-series | Deny | Caps compute cost |
 
### Locks
`CanNotDelete` on `rg-shared`, `rg-data`, `rg-mon` (kept groups). Temporary groups stay unlocked so they can be torn down.
 
## Build
Everything is in [`scripts/phase1-identity.sh`](../scripts/phase1-identity.sh). Steps marked `[PORTAL]` there needed the portal.
 
## Tests
 
| Test | Expected | Result |
|---|---|---|
| Dynamic groups fill by department | Priya, Sam in `grp-eng`; Dana in `grp-fin` | ✅ |
| Jordan (IT) resets a user's password | Works | ✅ |
| Jordan assigns an admin role | Denied | ✅ |
| Jordan deletes a resource | Denied | ✅ |
| Auditor browses the directory / edits a user | Reads / denied | ✅ |
| Contractor sees resource groups / creates a resource | Only `rg-app-dev` / denied | ✅ |
| Priya resets her own password (SSPR) | Works | ✅ |
| Create resource group without tags | Denied by policy | ✅ |
| Create resource group in East US | Denied by policy | ✅ |
| Create D-series VM | Denied by policy | ✅ |
| Create untagged resource | Inherits resource group's tags | ✅ |
| Delete locked resource group as Owner | Denied by lock | ✅ |
 
## Resources created
 
| Name | Type |
|---|---|
| jordan.reyes, priya.patel, sam.ortiz, dana.brooks, audit.reviewer | Users |
| breakglass | Emergency admin (Global Administrator) |
| alan.admin | Organizational admin account |
| Contractor | Guest user |
| grp-it, grp-eng, grp-fin, grp-auditors, grp-contractors | Security groups |
| Redbrush Operator (No Delete) | Custom role |
| 9 policy assignments | Policy |
| lock-no-delete (×3) | Locks |
| Entra ID P2 | 30-day trial, recurring billing off |
 
## What I learned
- **A personal Microsoft account can't do everything.** The account that created the tenant is external and was refused for licensing; an organizational admin account fixed it.
- **Groups and roles are separate.** A group is who, a role is what, a scope is where. Nothing grants access until a role is assigned to a group at a scope. Dynamic groups change membership automatically, not permissions.
- **Role-assignable groups are locked down on purpose.** Creating them and changing their members needs a Global Administrator, and the CLI's sign-in couldn't do it. Otherwise a User Administrator could add people to admin groups.
- **An `echo` after a command can lie.** My group function printed "created" even when creation failed; `&&` fixed it.
- **Policy can allow what Azure can't provide.** B1s passed policy but had no capacity in South Central US; only ARM-based B sizes (Bps v2) were available. Phase 3 will need an ARM64 image.
- **Messy errors still contain the answer.** The CLI crashed while printing one error; the real cause was in the `Code:` lines.
 
