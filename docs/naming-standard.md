# Naming standard

Based on Microsoft's Cloud Adoption Framework (CAF) abbreviations.

## Pattern

```
<type>-<workload>-<env>-<region>-<instance>
```

| Part | Meaning | Values |
|---|---|---|
| type | CAF resource abbreviation | see table below |
| workload | What it's for | `shared`, `identity`, `data`, `app`, `net`, `mon` |
| env | Environment | `prod`, `dev` |
| region | Region short code | `scus` (South Central US), `ncus` (North Central US) |
| instance | Two-digit counter | `01`, `02` |

Example: `rg-data-prod-scus-01`

## Exceptions

| Resource | Rule | Example |
|---|---|---|
| Storage account | 3–24 characters, lowercase letters and numbers only, globally unique. No dashes. | `stdataprodscus01` |
| Windows VM computer name | 15 characters max | `vmappprod01` |
| Management group | No region or instance | `mg-redbrush` |

## Abbreviations

| Resource | Abbreviation |
|---|---|
| group | `grp` |
| Management group | `mg` |
| Resource group | `rg` |
| Virtual network | `vnet` |
| Subnet | `snet` |
| Network security group | `nsg` |
| Application security group | `asg` |
| Public IP | `pip` |
| Bastion | `bas` |
| Load balancer | `lbi` (internal) / `lbe` (external) |
| Private endpoint | `pep` |
| Route table | `rt` |
| Virtual machine | `vm` |
| Virtual machine scale set | `vmss` |
| Managed disk | `disk` |
| App Service plan | `asp` |
| Web app | `app` |
| Container registry | `cr` (no dashes) |
| Container instance | `ci` |
| Container app | `ca` |
| Storage account | `st` |
| Key vault | `kv` |
| Log Analytics workspace | `log` |
| Recovery Services vault | `rsv` |
| Backup vault | `bvault` |
| Action group | `ag` |

_Check new resource types against the CAF abbreviation list before creating them, and add them here._
