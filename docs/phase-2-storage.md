# Phase 2: Storage

## Requirements
1. One storage account for company files. Survives a datacenter failure; a regional outage isn't required.
2. All staff get a shared drive. Engineering gets a place for project files.
3. Engineering can write project files; all other staff can read them. Nobody uses the account keys.
4. The contractor gets read-only access to project files for 7 days, revocable early.
5. Deleted or overwritten files are recoverable for 14 days. The shared drive gets restore points.
6. Project files untouched for 30 days move to cheaper storage automatically.
7. No anonymous or public access. TLS 1.2 or later.

## Design

| Decision | Choice | Why |
|---|---|---|
| Storage account | `stdataprodscus01` in `rg-data-prod-scus-01` | Naming standard with dashes removed: storage names must be lowercase letters and numbers and unique across Azure |
| Redundancy | ZRS | Copies in 3 separate datacenters in the region: the cheapest option that survives a building failure. Regional outage isn't required |
| Project files | Blob container `projects` | Accessed by people and later the portal app through Azure, not mounted as a drive |
| Shared drive | File share `shared` (100 GiB) | A network drive for office documents. Used through the portal only, since mounting needs keys or a domain service |
| All-staff group | `grp-all-staff`, dynamic: `user.extensionAttribute1 -eq "Employee"` | One group covers every department, including future ones. Only accounts marked as employees join, so admin, emergency and auditor accounts stay out |
| Engineering access | Storage Blob Data Contributor @ `projects` | Read and write, scoped to one container (least privilege) |
| All-staff access | Storage Blob Data Reader @ `projects`; Storage File Data Privileged Contributor @ account (for the shared drive) | Everyone reads project files and uses the shared drive |
| IT access | None on data; manages the account through the Operator role | Managing the account isn't the same as reading its data |
| Contractor | User delegation SAS on `projects`, read/list, 7 days | Signed with Entra credentials, so it works with keys off. 7-day maximum matches the requirement. Revoke early by revoking the account's user delegation keys |
| Data protection | Blob soft delete 14d, versioning, container soft delete 14d, file share soft delete 14d, share snapshots | One feature per way to lose data: deleted file, overwritten file, deleted container, deleted share; snapshots give restore points |
| Lifecycle | Blobs in `projects` not accessed for 30 days → Cold (last access tracking on) | Untouched files are unlikely to be opened soon, so Cold saves more than Cool. Trade-off: reads cost more, and a file deleted within 90 days is billed for 90 |
| Security | Shared key access off, anonymous blob access off, minimum TLS 1.2, HTTPS only | Turning keys off closes the loophole where anyone who can manage the account can list its keys and read everything, and enforces "no keys" |

### Management plane vs. data plane
Roles like Owner, Contributor and the Operator role manage the storage account itself. Reading or writing the files inside takes separate data roles (Storage Blob Data …). That separation only holds with shared key access off: listing keys is a management action, and a key opens all data.

## Build
Everything is in [`scripts/phase2-storage.sh`](../scripts/phase2-storage.sh).

## Checks (configuration)

| Check | Expected | Result |
|---|---|---|
| SKU / TLS / shared key / public blob | Standard_ZRS / TLS1_2 / False / False | ✅ |
| Blob soft delete / container soft delete / versioning / last access | 14 / 14 / True / True | ✅ |
| File share soft delete | 14 days | ✅ |
| Container and share | `projects`, `shared` | ✅ |
| Lifecycle rule | `projects-cold-after-30d` | ✅ |
| Roles on `projects` | Blob Data Contributor (grp-eng, me), Blob Data Reader (grp-all-staff) | ✅ |
| File data role on the account | Storage File Data Privileged Contributor (grp-all-staff) | ✅ |
| `grp-all-staff` members | Jordan, Priya, Sam, Dana (filled automatically) | ✅ |

## Tests (access)

| Test | Expected | Result |
|---|---|---|
| Upload to `projects` with Entra login (`--auth-mode login`) | Works | ✅ |
| List keys as admin, then use a key | Listing works, using the key is refused | ✅ |
| Contractor opens SAS URL | Read works | ✅ |
| Revoke delegation keys, open SAS URL again | Refused | ✅ |
| Delete a blob, then undelete it | Restored | ✅ |
| Priya uploads to `projects` | Works | ✅ |
| Dana reads / uploads | Read works / upload denied | ✅ |

### Finding: data roles don't make the account visible in the portal
Priya and Dana can reach the files through the CLI, but can't browse to the storage account in the portal: that needs Reader on the account itself. Data roles grant access to data only. Option for later: give `grp-all-staff` Reader on the storage account if staff need the portal.

## Resources created

| Name | Type |
|---|---|
| `stdataprodscus01` | Storage account (ZRS, StorageV2) |
| `projects` | Blob container |
| `shared` | File share |
| `projects-cold-after-30d` | Lifecycle rule |
| `grp-all-staff` | Dynamic security group |
| 4 data role assignments (+1 temporary for me) | RBAC |

## Cleanup after testing
- [ ] Remove my temporary Storage Blob Data Contributor assignment on `projects`.

## What I learned
- **A storage account is one resource with settings for everything inside it**; containers and shares group the data and are where access gets separated.
- **Blob vs. file share is mostly about compatibility.** File shares behave like a normal network drive for people and older software; blobs are reached by apps over HTTPS.
- **Owner can't read blobs.** Managing an account and reading its data are separate permissions, and account keys are the shortcut that breaks that separation.
- **Two requirements can conflict.** "No keys" ruled out service SAS even though it's revocable; user delegation SAS satisfied both.
- **Dynamic rules can't use every user field.** `employeeType` isn't supported, so staff are marked in `extensionAttribute1`.
- **The "move back to Hot on access" option only applies to Cool,** so it doesn't apply to a Cold rule (as far as I know).
- **Don't paste scripts that start with `set -euo pipefail`** into an interactive shell; run them as files.
