# TCK Additions for Temporal Semantic Compatibility

**Stage:** `v_sketch` (build-time study)  
**Feature file:** [`features/temporal_compatibility_tck.feature`](../../features/temporal_compatibility_tck.feature)

Every semantic guarantee extracted in [TEMPORAL-REVERSE-ENGINEERING.md](TEMPORAL-REVERSE-ENGINEERING.md) is backed by at least one executable Gherkin scenario in `features/temporal_compatibility_tck.feature`. Scenarios are tagged by required backend (`@backend:temporal`, `@backend:postgres`, `@backend:mongodb`, `@backend:kafka`, `@backend:redis`) and optional capability (`@capability:*`).

## Traceability & Backend Matrix

| Guarantee Tag | Principle / Concept | Temporal | Postgres | MongoDB | Kafka | Redis | Notes |
| :--- | :--- | :-: | :-: | :-: | :-: | :-: | :--- |
| `@guarantee:frontend-idem` | `RULE-IDEM-01` (same + mismatched payload) | Required | Required | Required | — | — | Payload hash checked before port call |
| `@guarantee:frontend-authz` | `RULE-AUTHZ-RES-01` (deny-by-default + audit) | Required | Required | Required | — | — | Enforced above ports |
| `@guarantee:history-atomic` | Atomic State + Event + Task commit | Required | Required | Required | — | — | Replica-set multi-doc tx on MongoDB |
| `@guarantee:rangeid-fencing` | `RULE-EPOCH-01` (`RangeID` / `epoch` fencing) | Required | Required | Required | — | — | Storage unconditionally rejects stale epoch |
| `@guarantee:durable-timer` | Crash-safe durable timers | Required | Required | Required | — | — | Never backed by Kafka or Redis |
| `@guarantee:updatable-timer` | Timer reschedule + epoch bump | Required | Required | Required | — | — | Old epoch firing is ignored |
| `@guarantee:matching-fairness` | Weighted fairness (`FAIRNESS_DISPATCH`) | Required | Required | Required | Required | — | Capability-gated |
| `@guarantee:sync-match-fallback` | Fast-path hint degradation | — | Required | Required | — | Required | Redis loss falls back to DB polling |
| `@guarantee:sticky-fallback` | Sticky cache eviction (`STICKY_CACHE`) | Required | Required | Required | — | — | Rebuilds cleanly without re-running steps |
| `@guarantee:heartbeat-checkpoint` | Resumable checkpoint on lease loss | Required | Required | Required | — | — | Persisted in durable storage |
| `@guarantee:heartbeat-cancel` | Cooperative cancellation via heartbeat | Required | Required | Required | — | — | Returned on heartbeat ack |
| `@guarantee:local-step` | Local step (`LOCAL_STEP`) & degradation | Required | Required | Required | — | — | Degrades transparently to queued job |
| `@guarantee:versioning` | Pinned DSL definition versioning | Required | Required | Required | — | — | In-flight v1 unaffected by v2 publish |
| `@guarantee:signal-with-start` | Atomic `SignalWithStart` | Required | Required | Required | — | — | Single transaction |
| `@guarantee:sync-update` | Validated sync Update (`SYNC_UPDATE`) | Required | Required | Required | — | — | Rejected update writes zero history |
| `@guarantee:saga` | LIFO Saga compensation + idempotency | Required | Required | Required | — | — | Deterministic keys on compensations |
| `@guarantee:continue-as-new` | History rollover with state snapshot | Required | Required | Required | — | — | Prior run remains readable in history |
| `@guarantee:visibility` | Typed search attributes query | Required | Required | Required | — | — | Eventually consistent read model |
| `@guarantee:durable-ai-mcp` | Crash-proof LLM & MCP tool loop | Required | Required | Required | — | — | Zero duplicate tool/LLM invocations |
| `@guarantee:hitl-approval` | Durable HITL approval + RBAC | Required | Required | Required | — | — | Zero worker threads held during wait |
| `@guarantee:kafka-rebalance-dedup` | Kafka rebalance replay + stale epoch | — | Required | Required | Required | — | Outbox + DB idempotency + `ce_epoch` |
| `@guarantee:redis-failover-safety` | Redis failover non-corruption | — | Required | Required | — | Required | Leases/state never touch Redis |

## CI Execution Cadence
- **Every PR (fast matrix):** `flow-runtime-temporal` (Temporal test server) + `flow-runtime-postgres` (Testcontainers PostgreSQL) + `eventbus-outbox` + `eventbus-inmemory`.
- **Nightly (full open-system matrix):** adds `flow-runtime-mongodb` (Testcontainers MongoDB single-node Replica Set), `eventbus-kafka` (Testcontainers Kafka 4.x KRaft), and `cache-redis` / `ratelimit-redis` (Testcontainers Redis Cluster).
