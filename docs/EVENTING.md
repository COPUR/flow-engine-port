# Eventing, Messaging and Cache Readiness

**Stage:** `v_sketch`

The design is ready for enterprise Kafka and distributed Redis **as optional adapters** for the Java products and the Java rewrite. The default stays PostgreSQL only. **The current orchestrator's no-Redis rule is unchanged:** these adapters are not for the Python runtime.

Aligned with Golden Principles module 30: RULE-KAFKA-01..04, RULE-REDIS-01..02, RULE-DIST-01, RULE-DIST-04, and RULE-DB-04 (transactional outbox).

## 1. EventBusPort

```java
public interface EventBusPort {
    void publish(String topic, String partitionKey, CloudEvent event);
    Subscription subscribe(String topic, String consumerGroup, EventHandler handler);
}
```

| Adapter | Role | Notes |
| :--- | :--- | :--- |
| `in-memory` | Tests and TCK | Deterministic, supports replay and simulated rebalance |
| `postgres-outbox` | **Default** | Transactional outbox relay; no broker; consumers idempotent by event id |
| `kafka` | Optional, enterprise | Kafka 4 in KRaft mode (no ZooKeeper) |

### Kafka adapter rules

- **Partition key = flow id or job id**, so all events of one execution stay ordered in one partition.
- **Manual commit** (`enable.auto.commit=false`, commit after successful processing).
- **Idempotent consumers** keyed by event id, backed by an inbox table with a unique constraint (RULE-DIST-04: real idempotency checked in the database).
- **Dead-letter topic (DLQ)** for poison events after bounded retries, without blocking the partition.
- **`min.insync.replicas >= 2`** with `acks=all`.
- **Cooperative-sticky** partition assignment for rebalances.
- **Producer epoch** carried in the CloudEvents extension attribute `epoch`; consumers drop events with a stale epoch (see PRINCIPLES.md, P3).
- **Exactly-once effect** is achieved by the transactional outbox plus idempotent handlers and consumers, **never by cross-system Kafka transactions**.

## 2. Schema Governance

- Every event uses the **CloudEvents 1.0 envelope** with a **versioned JSON Schema or Avro payload**.
- A **schema registry** stores payload schemas; producers validate before publishing.
- **CI runs a backward-compatibility check**; an incompatible change fails CI.
- **Schemas live in `COPUR/agentops-choreography`**, the shared published language (ADR-0001).

## 3. Topics and Consumer Groups as AUTHZ Resources

Topics and consumer groups are named resources under the AUTHZ-as-resource principle (`topic:<name>`, `consumergroup:<name>`). Access is expressed as ACL tuples `(principal, action, resource)`, deny by default, and every decision is audited.

## 4. Redis: Only Behind Ports, Never for Ownership

- Redis is allowed **only behind `CachePort` and `RateLimitPort`**.
- **Rate limiting** uses a cluster-safe Lua script with **hash tags** so multi-key scripts stay in one slot; counters have TTLs; exceeding the limit returns 429 with `Retry-After` (RULE-DIST-01).
- **Cache** entries always have a TTL, use collision-free namespaces and explicit invalidation (RULE-REDIS-02).
- **Loss-tolerant:** Redis failover degrades to deny or allow per policy, without corrupting state.
- Redis is **never the source of truth for leases, ownership or locks**. No Redlock without fencing. Leases, ownership, leader and deploy locks stay in PostgreSQL or the engine with epoch fencing.
- **Redis Streams** may be used only where the RULE-REDIS-01 durability criteria are met and an idempotent consumer exists.

## 5. Verification

TCK scenarios in [features/tck_contract.feature](../features/tck_contract.feature): Kafka consumer replay deduplicated; rebalance mid-step causes no double side effect; Redis failover degrades per policy without corrupting state; schema-incompatible change fails CI.
