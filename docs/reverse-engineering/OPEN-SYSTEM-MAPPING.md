# Open-System Backend Mapping

**Stage:** `v_sketch` (build-time study)  
**Golden Principle (`RULE-OPEN-01`):** Every Temporal capability maps to an engine-neutral port that can run on Temporal **or** on an open system built from PostgreSQL, MongoDB, distributed Kafka (4.x KRaft), and Redis.

---

## 1. Backend Role Governance (Allowed vs. Forbidden Roles)

This table is a **hard architectural invariant**. Violations fail CI via ArchUnit and code review.

| Role | Temporal Adapter | PostgreSQL | MongoDB (Replica Set) | Kafka 4.x (KRaft) | Redis (Standalone / Cluster) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Execution History (Source of Truth)** | **NO** (projection only) | **YES** (primary SoT) | **YES** (alternative SoT) | **NO** (transport / compacted snapshot only) | **FORBIDDEN** |
| **Mutable Execution State** | **YES** (when active engine) | **YES** | **YES** | **NO** (compacted projection only) | **FORBIDDEN** (cache only) |
| **Leases & Ownership (`RULE-EPOCH-01`)** | **YES** (internal `RangeID`) | **YES** (conditional SQL `WHERE epoch = ?`) | **YES** (`findOneAndUpdate` with `epoch`) | **NO** (carries epoch header; never mints leases) | **FORBIDDEN** (Redlock without fencing is unsafe) |
| **Idempotency Store (`RULE-IDEM-01`)** | **NO** (supplemented by our store) | **YES** (unique index + `payload_hash`) | **YES** (compound unique index + TTL) | **NO** (consumer dedup reads DB store) | **FORBIDDEN** (ephemeral cache only) |
| **RBAC Policy & Audit (`RULE-AUTHZ-RES-01`)** | **NO** | **YES** | **YES** | **NO** (audit events may stream out) | **FORBIDDEN** (read cache with TTL only) |
| **Work Queue / Task Dispatch** | **YES** (Matching Service) | **YES** (`SKIP LOCKED` + `LISTEN/NOTIFY`) | **YES** (`findOneAndUpdate` + Change Streams) | **YES** (partitioned task topics + consumer groups) | **OPTIONAL FAST PATH ONLY** (Streams hint backed by DB) |
| **Durable Timers & Schedules** | **YES** (Timer Queue / Schedules) | **YES** (indexed `due_at` table + sweeper) | **YES** (indexed `dueAt` collection + sweeper) | **NO** (no native arbitrary delay) | **FORBIDDEN** (keyspace expiry is unreliable) |
| **Domain Event Bus (`EventBusPort`)** | **NO** | **YES** (Transactional Outbox relay) | **YES** (Outbox + Change Streams relay) | **YES** (enterprise distributed event bus) | **FORBIDDEN** (Pub/Sub drops messages; Streams not SoT) |
| **Visibility / Search Index** | **YES** (projected) | **YES** (SQL + JSONB/GIN indexes) | **YES** (compound/wildcard indexes) | **NO** (feeds downstream search index) | **FORBIDDEN** |
| **Read Cache (`CachePort`)** | **NO** | **NO** | **NO** | **NO** | **YES** (loss-tolerant, TTL-bounded) |
| **Rate Limiting (`RateLimitPort`)** | **NO** (internal only) | **YES** (fallback) | **YES** (fallback) | **NO** | **YES** (atomic Lua scripts with cluster hash tags) |

> **Why Redis is never allowed for Leases or State:** Distributed Redis locking (Redlock) cannot prevent split-brain writes after GC pauses or async replication failover without a storage-enforced monotonic fencing token. Using Redis for leases directly violates `RULE-EPOCH-01`. Redis is strictly limited to `CachePort`, `RateLimitPort`, and an optional loss-tolerant `FastDispatchPort` (Redis Streams wakeup hints) backed by durable PostgreSQL or MongoDB state.

---

## 2. Reference Open-System Topologies

```mermaid
flowchart LR
    subgraph App["Flow Engine Core (Java 25 / Spring Boot 4 / Spring AI)"]
        API["API + AUTHZ + IDEM"]
        DOM["Domain + DSL State Machine<br/>(Zero Vendor Imports)"]
        PORTS["Ports: FlowRuntime, Job, Schedule, History,<br/>Lease, EventBus, Cache, RateLimit, Visibility"]
    end

    subgraph OptionA["Topology A: Minimal (Zero Broker)"]
        PG1["PostgreSQL<br/>(History + State + SKIP LOCKED + Timers + Outbox + Leases + Visibility)"]
    end

    subgraph OptionB["Topology B: Enterprise Open System (Postgres)"]
        PG2["PostgreSQL<br/>(SoT: History, State, Leases, Timers, Outbox)"]
        K1["Kafka 4.x KRaft<br/>(EventBus + Partitioned Task Dispatch)"]
        R1["Redis Cluster<br/>(Cache + Lua RateLimit + Optional Streams Hint)"]
    end

    subgraph OptionC["Topology C: Document Open System (MongoDB)"]
        MG["MongoDB Replica Set<br/>(SoT: Txns, Change Streams, Epoch Leases, TTL, Visibility)"]
        K2["Kafka 4.x KRaft<br/>(EventBus + Partitioned Task Dispatch)"]
        R2["Redis Cluster<br/>(Cache + Lua RateLimit)"]
    end

    subgraph OptionD["Topology D: Temporal Hybrid"]
        TMP["Temporal Cluster<br/>(Runtime Adapter)"]
        PG3["PostgreSQL / MongoDB<br/>(Own ExecutionHistory SoT + IDEM + AUTHZ)"]
    end

    API --> DOM --> PORTS
    PORTS -.-> OptionA
    PORTS -.-> OptionB
    PORTS -.-> OptionC
    PORTS -.-> OptionD
```

---

## 3. Temporal `RangeID` vs. `RULE-EPOCH-01`

Temporal's History Service prevents split-brain shard ownership using a monotonically increasing `RangeID`:
1. When Host B takes over Shard `S` from Host A, Host B executes a conditional update incrementing `shards.range_id` from `N` to `N+1`.
2. Every subsequent persistence write by Host A carries `IF range_id == N`.
3. Because storage now holds `N+1`, Host A's delayed write is rejected unconditionally by the database, even if Host A experienced a 30-second GC pause and still believes it holds the lease.

**This is the exact same invariant as `RULE-EPOCH-01`:**

| Concept | Temporal Internal | Our Engine-Neutral Model (`LeasePort` + `RULE-EPOCH-01`) |
| :--- | :--- | :--- |
| Scope of ownership | History Shard | Job lease, Flow execution lock, Partition/Worker leader, Deploy lock, Config generation |
| Monotonic token | `RangeID` (`int64`) | `epoch` (`long`, strictly increasing) |
| Acquisition | CAS increment on `shards` table | `LeasePort.acquire(resourceKey, ownerId, ttl)` → returns `Lease(epoch)` |
| Storage fencing | `WHERE shard_id = ? AND range_id = ?` | Postgres: `WHERE id = ? AND epoch = ?` · MongoDB: `findOneAndUpdate({ _id, epoch })` |
| Event-bus fencing | Replication stream version | CloudEvents `ce_epoch` header; consumers drop/ignore events with `epoch < latest_seen_epoch` |
| Failure mode | `ShardOwnershipLostError` → drop shard | `StaleEpochException` → abort mutation, release in-memory state, no retry with old epoch |

---

## 4. Capability-by-Capability Backend Matrix

| Temporal Capability | Our Port | Temporal Adapter | PostgreSQL Adapter | MongoDB Adapter (Replica Set) | Kafka 4.x (KRaft) Role | Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Workflow Start + ConflictPolicy** | `FlowRuntimePort` | `WorkflowIdConflictPolicy` + our `idempotency_records` | `INSERT ... ON CONFLICT (ns, idempotency_key)` + `payload_hash` check | Compound unique index `{ns, idempotencyKey}` inside replica-set txn + `payloadHash` check | Publishes `FlowStarted` CloudEvent via Outbox | Optional negative/positive cache only (never authoritative) |
| **Atomic State + History + Task** | `FlowRuntimePort` + `ExecutionHistoryPort` | Temporal History atomic tx + async projection to our `ExecutionHistoryPort` | Single ACID SQL transaction: `flow_executions` + `execution_events` + `outbox_events` + `jobs` | Multi-document ACID transaction (replica set required): `executions` + `events` + `outbox` + `jobs` | Outbox relay publishes to Kafka; consumers deduplicate via DB idempotency store | Not used |
| **Shard / Execution Ownership Fencing** | `LeasePort` | Temporal internal `RangeID` + our `LeasePort` for cutover | `UPDATE leases SET owner=?, epoch=epoch+1, expires_at=? WHERE key=? AND (expires_at < now() OR owner=?)` | `findOneAndUpdate({ _id: key, $or: [{ expiresAt: { $lt: now } }, { owner }] }, { $inc: { epoch: 1 }, $set: { owner, expiresAt } })` | `ce_epoch` header on every event; stale-epoch producer events discarded by consumer | **FORBIDDEN** |
| **Task Queue Dispatch** | `JobPort` | Matching Service (4+ partitions) | `SELECT ... FOR UPDATE SKIP LOCKED` ordered by `(fairness_round, priority, created_at)` + `LISTEN/NOTIFY` wakeup | `findOneAndUpdate` on `status: READY` ordered by `(fairnessRound, priority, createdAt)` + Change Streams wakeup | Partitioned task topics (`key = flowId` or `fairnessKey`); `cooperative-sticky` rebalance; manual commit; DLQ; `min.insync.replicas >= 2` | Optional `XADD`/`XREADGROUP` dispatch hint; worker still claims durable lease in PG/Mongo |
| **Sync Match (Low Latency)** | `JobPort` + optional `FastDispatchPort` | Native in-memory Matching sync match | `LISTEN/NOTIFY` wakes idle worker immediately (<5 ms), worker claims via `SKIP LOCKED` | Change Streams `insert`/`update` wakes idle worker immediately, worker claims via `findOneAndUpdate` | Kafka consumer receives push immediately without polling DB | Redis Streams `XREADGROUP BLOCK` wakes worker in <1 ms; DB lease confirms ownership |
| **Sticky Queue / Replay Cache** | `FlowRuntimePort` (`STICKY_CACHE`) | Native Temporal sticky queue (5 s fallback) | Optional local worker cache keyed by `(flowId, lastEventSeq)`; miss reloads from `flow_executions` | Same: worker cache keyed by `(flowId, lastEventSeq)`; miss reloads from `executions` doc | Kafka partition affinity naturally routes same `flowId` to same consumer instance (sticky by partition!) | Optional `CachePort` for hot read-only execution state snapshots (invalidated by `epoch`/`seq`) |
| **Priority & Fairness** | `JobPort` (`FAIRNESS_DISPATCH`) | Native Task Queue priority & fairness keys | Weighted round-robin fairness cursor table + `SKIP LOCKED` per fairness bucket | Weighted round-robin fairness cursor doc + `findOneAndUpdate` per fairness bucket | Separate priority topics or weighted consumer poll; **limitation:** Kafka consumer groups do not natively do dynamic per-key weighted fairness without a scheduler layer | Rate-limit buckets per fairness key via Lua script |
| **Durable Timers & Retry Backoffs** | `FlowRuntimePort` / `TimerStorePort` | History Timer Queue | `timers` table indexed on `(status, due_at)`; leased sweeper claims due batches with `SKIP LOCKED` + `epoch` | `timers` collection indexed on `{ status: 1, dueAt: 1 }`; leased sweeper claims due batches with `findOneAndUpdate` | Kafka has no arbitrary delay queue; timers MUST live in PG/Mongo and publish to Kafka when due | **FORBIDDEN** (Redis TTL expiry is lazy and drop-prone) |
| **Activity Heartbeats & Checkpoints** | `JobPort` | SDK throttled heartbeat RPC + timeout timer | `UPDATE jobs SET heartbeat_at=now(), checkpoint=? WHERE id=? AND epoch=?` (returns `cancel_requested`) | `findOneAndUpdate({ _id, epoch }, { $set: { heartbeatAt: now, checkpoint } })` (returns `cancelRequested`) | Optional heartbeat telemetry topic; authoritative checkpoint stays in PG/Mongo | Optional debounce cache before DB flush (must flush before heartbeat timeout) |
| **Signals & SignalWithStart** | `FlowRuntimePort` | Native `SignalWorkflow` / `SignalWithStart` | Single SQL tx: upsert `flow_executions` if `SignalWithStart`, append `SignalReceived` event, enqueue step advance | Single replica-set tx: upsert `executions`, append `SignalReceived`, enqueue step advance | Signal commands can arrive via Kafka topic keyed by `flowId`, applied idempotently | Not used |
| **Queries (Read-Only)** | `FlowRuntimePort` | Worker query handler (replay/cache) | Direct read from materialized `flow_executions.state_json` (no replay needed!) | Direct read from `executions.state` document (no replay needed!) | Compacted state-snapshot topic can feed read replicas | `CachePort` read-through with short TTL / version key |
| **Updates (Sync Validated)** | `FlowRuntimePort` (`SYNC_UPDATE`) | Native synchronous Update RPC | Synchronous API validates against `flow_executions` under optimistic `epoch` lock, commits event + state, returns result directly | Same: synchronous API validates inside replica-set txn with `epoch` check, returns result directly | Not ideal for sync request-response; use DB direct path or request-reply correlation topic | Not used |
| **Visibility & Search Attributes** | `OpsInsightPort` / `VisibilityPort` | Temporal Visibility (SQL/ES) | `execution_visibility` table with typed columns + `JSONB` GIN index, updated in same tx or async outbox | `execution_visibility` collection with compound + wildcard indexes, updated via Change Streams or same tx | Kafka Connect / consumer projects CloudEvents to OpenSearch/Elasticsearch if enterprise scale needed | Optional short-TTL dashboard count cache |
| **Schedules (Cron/Interval/Overlap)** | `SchedulePort` | Temporal Schedules | `schedules` table with `next_fire_at`, overlap policy check in tx, leased scheduler with `epoch` | `schedules` collection with `nextFireAt`, overlap policy check in replica-set tx, leased scheduler with `epoch` | Emits `ScheduleTriggered` CloudEvent | Not used |
| **Retention & Expiry** | `ExecutionHistoryPort` | Namespace retention + Archival | Partitioned `execution_events` table (drop old partitions) + archive to S3/object storage | Native **TTL indexes** on `idempotency_records` and closed `execution_visibility` docs; archive history before drop | Topic retention / compaction policies | Native TTL on cache keys |
| **Downstream Rate Limiting** | `RateLimitPort` | Task Queue rate limit | Token bucket table (fallback for single-node/small clusters) | Token bucket collection (fallback) | Consumer pause/resume backpressure | **Primary:** Redis Cluster atomic Lua token-bucket/GCRA with `{tenant}` hash tags |

---

## 5. Kafka 4.x KRaft vs. Temporal Matching: Key Trade-Offs

Using Kafka as a distributed task queue is attractive for throughput and horizontal partitioning, but **Kafka Consumer Groups are NOT a drop-in replacement for Temporal Matching**:

1. **Head-of-Line Blocking:** A Kafka partition is strictly ordered per consumer. If job A takes 10 minutes on partition 3, job B on partition 3 waits unless the consumer decouples polling from execution (which complicates manual offset commits). Temporal Matching tracks every task lease independently.
2. **Rebalance Storms:** Under `cooperative-sticky` rebalance, partitions move cleanly, yet in-flight jobs can still be redelivered if a worker exceeds `max.poll.interval.ms`. Therefore:
   - **Rule:** Every Kafka-dispatched job MUST still acquire a fenced `LeasePort` lease in PostgreSQL/MongoDB and check `RULE-IDEM-01` before executing side effects.
3. **No Arbitrary Per-Message Delay:** Kafka cannot natively sleep a single message for 37 minutes (retry backoff or user timer). All timers stay in PostgreSQL or MongoDB and publish to Kafka only when due.
4. **Compacted Topics for Snapshots:** Kafka log-compacted topics (`cleanup.policy=compact`, key = `flowId`) are well suited for publishing **latest execution state snapshots** to AOUI and downstream read models, while PostgreSQL/MongoDB remains the authoritative append-only `ExecutionHistoryPort`.
5. **Mandatory Kafka 4.x Rules:** KRaft mode (no ZooKeeper), consistent partition key (`flowId` or `fairnessKey`), manual offset commit after durable ack, Dead Letter Queue (DLQ) topic for poison messages, `min.insync.replicas >= 2`, and `cooperative-sticky` partition assignor.
