# MongoDB and Redis Gap Analysis in Existing `v_sketch`

**Stage:** `v_sketch` (build-time study)  
**Audited Repository:** `flow-engine-port` (current `main` branch)  
**Audit Method:** Full repository scan of `docs/`, `features/`, `pom.xml`, and `.github/workflows/ci.yml`.

---

## 1. Current State Verified in `flow-engine-port`

- **Ports currently declared (12):** `FlowRuntimePort`, `JobPort`, `SchedulePort`, `ExecutionHistoryPort`, `EventBusPort`, `LeasePort`, `CachePort`, `RateLimitPort`, `SchemaRegistryPort`, `OpsInsightPort`, `AgentSessionPort`, `KnowledgePort`.
- **MongoDB references in repo:** **0** (PostgreSQL is currently assumed as the only durable storage backend across `HLD.md`, `PRINCIPLES.md`, `ADR-0002`, and `COSMIC_CFP.md`).
- **Redis references in repo:** **38** — `CachePort` and `RateLimitPort` are already defined and Redis is properly forbidden from holding leases/ownership, **but** optional Redis Streams fast-path dispatch and explicit ArchUnit prohibitions for MongoDB/Redis misuse are not yet specified.

---

## 2. MongoDB Gaps Identified

| # | Gap in Current `v_sketch` | Impact | Proposed Fix |
| :-: | :--- | :--- | :--- |
| **M1** | **No storage-neutral persistence ports:** `PRINCIPLES.md` and `HLD.md` hardcode Postgres tables (`idempotency_records`, `authz_policies`, `authz_audit`, `outbox_events`, `flow_executions`) directly instead of placing them behind storage ports. | Adding MongoDB would duplicate application-service persistence logic or leak `spring-data-mongodb` into the domain. | Introduce storage-neutral ports: `IdempotencyStorePort`, `AuthzStorePort`, `VisibilityPort`, `TimerStorePort`, and `OutboxStorePort` (or group under a cohesive `StoragePort` SPI with Postgres and MongoDB starters). |
| **M2** | **No `ExecutionHistoryPort` MongoDB adapter:** `ADR-0002` states *"Our own ExecutionHistory (event log in Postgres)"*. | Prevents running the open system with MongoDB as the ExecutionHistory source of truth. | Generalize `ADR-0002` wording to *"durable ExecutionHistory store (PostgreSQL or MongoDB)"* and add `history-store-mongodb` starter using append-only `execution_events` collection with compound unique index `{ flowId: 1, seq: 1 }`. |
| **M3** | **No `flow-runtime-mongodb` adapter module:** Only `flow-runtime-temporal` and `flow-runtime-postgres` exist in `ADR-0002`. | Cannot pass the shared TCK on MongoDB. | Add `flow-runtime-mongodb` Maven module & Spring Boot starter using **MongoDB Replica Set multi-document ACID transactions**, `findOneAndUpdate` with monotonic `epoch` for `LeasePort` and `JobPort`, Change Streams for low-latency dispatch/outbox relay, and TTL indexes for retention. |
| **M4** | **No Replica Set prerequisite documented:** MongoDB multi-document transactions and Change Streams **require a Replica Set** (standalone `mongod` fails at runtime). | Silent failure or broken atomicity in local/CI environments. | Document Replica Set as a mandatory prerequisite for `flow-runtime-mongodb` and configure Testcontainers `MongoDBContainer` in single-node replica-set mode in nightly CI. |
| **M5** | **Missing ArchUnit rule for MongoDB imports:** `ADR-0002` lists ArchUnit bans for `io.temporal`, `org.apache.kafka`, and Redis clients, but not `com.mongodb` or `org.springframework.data.mongodb`. | MongoDB client types could leak into domain modules. | Add `com.mongodb..*` and `org.springframework.data.mongodb..*` to the ArchUnit forbidden-outside-adapters fitness function. |

---

## 3. Redis Gaps Identified

| # | Gap in Current `v_sketch` | Impact | Proposed Fix |
| :-: | :--- | :--- | :--- |
| **R1** | **No optional fast-path dispatch port for Redis Streams:** `HLD.md` restricts Redis strictly to `CachePort` and `RateLimitPort`. | Cannot use Redis Streams (`XADD`/`XREADGROUP`) as an optional sub-millisecond wakeup/dispatch fast path (mirroring Temporal's sync match) without violating `HLD.md`. | Add an optional `FastDispatchPort` (no-op default; Redis Streams adapter optional) whose contract explicitly mandates: **hints only**, durable job state & `LeasePort` epoch claim remain in PostgreSQL or MongoDB, and consumers are idempotent (`RULE-IDEM-01`). |
| **R2** | **Redis Cluster Lua hash-tag contract not formalized on `RateLimitPort`:** Multi-key Lua scripts fail with `CROSSSLOT` on Redis Cluster unless keys share a `{hashTag}`. | Production outage when moving from standalone Redis to distributed Redis Cluster. | Require every `RateLimitPort` bucket key in the Redis adapter to embed a deterministic hash tag (e.g., `rl:{<tenantOrDownstream>}:<action>`) and add a Redis Cluster Testcontainers test. |
| **R3** | **No explicit ArchUnit / Spring bean guardrail blocking Redis in `LeasePort` or `ExecutionHistoryPort`:** The rule is written in prose only. | Future contributor could accidentally wire a Redlock library into `LeasePort`. | Add an ArchUnit rule forbidding any Redis client (`io.lettuce..*`, `redis.clients..*`, `org.redisson..*`, `org.springframework.data.redis..*`) inside `LeasePort`, `ExecutionHistoryPort`, `IdempotencyStorePort`, or `TimerStorePort` implementations. |

---

## 4. Proposed Port Changes (Java 25 Sketches)

```java
// 1. Storage-neutral idempotency store (implemented by Postgres and MongoDB starters)
public interface IdempotencyStorePort {
    IdempotencyDecision checkOrReserve(
        String namespace,
        String operationType,
        String idempotencyKey,
        String payloadHash,
        Instant expiresAt
    );
    void recordResult(String namespace, String operationType, String idempotencyKey, byte[] serializedResult);
}

// 2. Storage-neutral visibility / search projection (implemented by Postgres, MongoDB, or Temporal/ES)
public interface VisibilityPort {
    void upsertExecution(ExecutionSummary summary, Map<String, SearchAttributeValue> attributes);
    Page<ExecutionSummary> query(VisibilityQuery query);
    long count(VisibilityQuery query);
}

// 3. Storage-neutral durable timer store (implemented by Postgres and MongoDB; NEVER Kafka or Redis)
public interface TimerStorePort {
    void schedule(TimerId id, Instant dueAt, long epoch, TimerPayload payload);
    boolean reschedule(TimerId id, long expectedEpoch, Instant newDueAt); // increments epoch atomically
    List<ClaimedTimer> claimDueBatch(Instant now, int limit, String ownerId, Duration leaseTtl);
    void markFired(TimerId id, long epoch);
}

// 4. Optional low-latency dispatch hint (no-op default; optional Redis Streams adapter)
// INVARIANT: Loss of any hint MUST NOT lose work; durable storage + LeasePort remain authoritative.
public interface FastDispatchPort {
    void publishHint(String queueName, String jobId, int priority);
    Subscription subscribeHints(String queueName, String consumerGroup, Consumer<DispatchHint> listener);
}
```

---

## 5. Summary of Required `v_sketch` Updates (for `v_draft` Enrichment)

1. Update `ADR-0002` and `HLD.md` to recognize **MongoDB (Replica Set)** as a first-class durable storage & runtime option alongside PostgreSQL.
2. Add `IdempotencyStorePort`, `VisibilityPort`, `TimerStorePort`, `AuthzStorePort`, and optional `FastDispatchPort` to the port catalog.
3. Extend ArchUnit fitness functions to forbid `com.mongodb..*` / `org.springframework.data.mongodb..*` outside adapters and forbid Redis clients inside any durability/lease/timer port.
4. Add nightly Testcontainers jobs for MongoDB Replica Set, Kafka 4.x KRaft, and Redis Cluster running `features/temporal_compatibility_tck.feature`.
