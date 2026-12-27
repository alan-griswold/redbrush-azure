# Tagging standard

Every resource group must have these tags. Resources inherit them from their resource group. Azure Policy enforces this starting in Phase 1.

## Required tags

| Tag | Meaning | Allowed values |
|---|---|---|
| `env` | Environment | `prod`, `dev` |
| `owner` | Who is responsible | Email or alias |
| `cost-center` | Who pays | `cc-it`, `cc-eng`, `cc-fin`, `cc-shared` |

## Rules
- Tag names are lowercase with dashes.
- Tags go on the resource group. Policy copies them down to resources.
- A resource group without all three tags gets denied by policy.

## Why these three
_Write a sentence or two: what question does each tag answer for the business?_
