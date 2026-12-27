# Decision log

One entry per meaningful design choice. Newest at the bottom.

## Template

```
## ADR-000: Title
Date:
Status: Accepted / Replaced by ADR-xxx

Context: What problem or requirement forced a decision?
Options considered:
Decision:
Why:
Trade-offs: What this costs or gives up.
```

---

## ADR-001: Primary and disaster recovery regions

**Date:** 2026-12-27
**Status:** Accepted

### Context

Redbrush needs to decide where its resources live. The primary region should be close to staff in Texas for low latency and must keep data in the US, which defense customers typically require. Keeping everything in one region creates a single point of failure, so a second region is needed for disaster recovery.

### Options considered

1. East US only
2. South Central US + Central US
3. South Central US + North Central US (official Azure region pair)

### Decision

Primary: South Central US. Disaster recovery: North Central US.

### Why

- South Central US is closest to Redbrush's staff, giving the lowest latency for daily work.
- North Central US is South Central's official region pair:
  - Microsoft rolls out updates to one region of a pair at a time.
  - In a widespread outage, one region of each pair is prioritized for recovery.
  - Geo-redundant storage automatically replicates to the paired region.
- About 1,000 miles apart, so one regional disaster is unlikely to hit both.
- Both regions are in the US, so data stays in the country.

### Trade-offs

- East US often gets new services first and has the widest selection; some services may arrive later in these regions.
- North Central US may not support availability zones (verify), so the DR region has less protection inside itself.
- Running two regions costs more (replication, standby resources) and adds complexity. Failover isn't automatic and must be tested (Phase 5).
- Using the pair ties DR to North Central US; switching later means losing the pairing benefits.
## ADR-002: Naming and tagging standard
Date:
Status: Accepted

Context:
Options considered:
Decision: CAF abbreviations and three required tags. See the naming and tagging standards.
Why:
Trade-offs:

## ADR-003: Cost controls
Date:
Status: Accepted

Context: Free trial credit expires around Jan 15. After upgrading to pay-as-you-go there is no spending cap.
Options considered:
Decision:
Why:
Trade-offs:
