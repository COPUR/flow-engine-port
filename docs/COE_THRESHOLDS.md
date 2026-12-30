# Center of Excellence (CoE) Thresholds

**Stage:** `v_sketch`

Thresholds for operational excellence, resilience, performance, I/O budgets, exception handling, EU DORA and business continuity. Per-PR CoE review is non-blocking: findings become debt attached to the next work item of the family.

## 1. Decoupling and Operational Excellence

| Metric | Threshold |
| :--- | :--- |
| `io.temporal` dependencies outside `flow-engine-adapter-temporal` | **0** (ArchUnit, CI) |
| Direct engine calls from AOUI | **0** |
| TCK scenarios passing on every released adapter | **100%** (capability skips reported, not hidden) |
| Concept rows in CONCEPTS.md with at least one TCK scenario | **100%** |
| Handlers with engine imports | **0** |
| Records or events containing personal names, locations, host paths or secrets | **0** |

## 2. Resilience and Reliability

| Metric | Threshold |
| :--- | :--- |
| Acknowledged starts, submits, signals or updates lost after crash | **0** |
| Duplicate jobs created by duplicate JobId with `USE_EXISTING` | **0** |
| Jobs resumed from a checkpoint other than the last recorded one after lease expiry | **0** |
| Lease expiry detection delay | **≤ lease duration + 5 s** |
| Fairness starvation: a ready fairness key not served within one weighted round | **0** |
| Outbox delivery | **≥ 99.9%**, at-least-once, consumers idempotent |
| Ops Insight false "healthy" on unreadable backend | **0** |
| Ops Insight calls without an audit record | **0** |
| Stuck execution detected by the system before the owner reports it | **≥ 95%** of stalls |
| Availability of the Flow Engine API | **≥ 99.5%** monthly |

## 3. Performance

| Metric | Target | Notes |
| :--- | :--- | :--- |
| Job submit latency (API → persisted) | **p95 ≤ 50 ms**, **p99 ≤ 100 ms** | Local deployment |
| Flow start latency | **p95 ≤ 100 ms**, **p99 ≤ 200 ms** | |
| Dispatch latency, ready job → worker start (own engine) | **p95 ≤ 250 ms** with LISTEN/NOTIFY | Fallback poll interval ≤ 1 s |
| Signal delivery to waiting step | **p95 ≤ 250 ms** | |
| Update round trip (validated) | **p95 ≤ 300 ms** | |
| History read, 1,000 events | **p95 ≤ 200 ms** | |
| SSE event propagation, commit → client | **p95 ≤ 500 ms** | |
| Ops Insight query | **p95 ≤ 1 s** | Bounded result size |
| Sustained job throughput (own engine) | **≥ 200 jobs/s** per instance | Verified by volume test |

## 4. I/O Budgets

| Operation | Budget |
| :--- | :--- |
| Job claim batch | 1 claim query per batch (≤ 32 jobs), `FOR UPDATE SKIP LOCKED` |
| Heartbeat | 1 write per heartbeat; heartbeat interval ≥ 1 s and ≤ lease duration / 3 |
| Step transition | ≤ 3 writes (event append, snapshot update, outbox) in 1 transaction |
| History read | 1 indexed range query per page (≤ 500 events) |
| Ops Insight `stuckExecutions` | ≤ 4 reads, result ≤ 500 rows |
| Ops Insight `queueHealth` | ≤ 2 reads per queue group |
| AOUI list view refresh | ≤ 3 API calls; live updates via SSE, no polling faster than every 10 s |
| Timer sweep | 1 indexed query per sweep, batch ≤ 500 |

## 5. Volume Tests (own engine)

- **Fairness:** 1,000,000 jobs across at least 100 fairness keys with skewed load (one key holds 80% of the backlog). Pass: no ready key waits more than one weighted round; per-key service share within ±10% of its weight share.
- **Leases:** 100,000 running jobs, then kill 50% of workers at once. Pass: every orphaned job is re-queued within the lease threshold, resumes from its last checkpoint, and no job is run concurrently by two workers.
- Volume tests run nightly at production scale; results are recorded against these thresholds.

## 6. Exception Handling

- Every external I/O maps to an `EX-*` code with a bounded timeout.
- No exception path reports success on partial persistence.
- Retryable and non-retryable failures are separated in metrics.

## 7. DORA and Business Continuity

| Category | Metric | Target |
| :--- | :--- | :--- |
| DORA | Change lead time | Median ≤ 1 day |
| DORA | Change failure rate | ≤ 15% (ratchet ≤ 10%) |
| DORA | MTTR for an engine defect | ≤ 30 min (rollback) |
| BCP | RPO — process crash | 0 acknowledged commands |
| BCP | RPO — disk loss | ≤ 15 min with backups and WAL archiving |
| BCP | RTO — API restart | ≤ 2 min |
| BCP | RTO — worker restart | ≤ 2 min; orphaned jobs recovered by lease expiry |
| BCP | Adapter switch (new starts) | ≤ 15 min configuration change after TCK green |
