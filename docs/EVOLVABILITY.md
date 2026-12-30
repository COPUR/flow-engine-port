# Evolvability: No Hard Infrastructure Dependency

**Stage:** `v_sketch`

**Owner requirement:** Temporal, Kafka and Redis must never be a hard dependency, and the design must stay changeable. See [ADR-0002](adr/ADR-0002-evolvability-and-infrastructure-ports.md).

## 1. Every infrastructure concern sits behind a port

| Concern | Port | Adapters (each its own Maven module and Spring Boot starter) |
| :--- | :--- | :--- |
| Flow execution | `FlowRuntimePort` | `flow-runtime-temporal`, `flow-runtime-postgres` (own engine), `flow-runtime-inmemory` |
| Standalone jobs | `JobPort` | same runtime modules |
| Schedules | `SchedulePort` | same runtime modules |
| Execution history | `ExecutionHistoryPort` | own Postgres event log (source of truth); Temporal history projected into it |
| Event transport | `EventBusPort` | `eventbus-outbox` (default), `eventbus-inmemory`, `eventbus-kafka` |
| Leases and ownership | `LeasePort` (epoch fencing) | `lease-postgres`, `lease-inmemory` |
| Cache | `CachePort` | `cache-inmemory` (default), `cache-redis` (optional) |
| Rate limiting | `RateLimitPort` | `ratelimit-postgres` or in-memory (default), `ratelimit-redis` (optional) |
| Schemas | `SchemaRegistryPort` | `schema-registry-postgres` (default), external registry adapter optional |
| Agent sessions, Ops Insight, Knowledge | `AgentSessionPort`, `OpsInsightPort`, `KnowledgePort` | implemented on top of the ports above per runtime |

**Swapping is a dependency plus config profile change, never a domain code change.** Example: replace starter `flow-runtime-temporal` with `flow-runtime-postgres` and set profile `runtime-postgres`.

## 2. Fitness functions in CI

- **ArchUnit:** `io.temporal..` only in the Temporal runtime module; `org.apache.kafka..` only in `eventbus-kafka`; Redis client packages (`io.lettuce..`, `redis.clients..`, `org.springframework.data.redis..`) only in `cache-redis` and `ratelimit-redis`.
- **Dependency analysis** (Maven dependency plugin `analyze`): no undeclared or unused dependencies; domain and ports modules declare no infrastructure dependency.
- **TCK matrix** (section 3).
- **Schema compatibility check** for event payloads.

## 3. Shared TCK against every adapter

The shared Gherkin TCK ([features/tck_contract.feature](../features/tck_contract.feature)) runs against **every** adapter.

**Decision:** from `v0.1`, CI must always run the TCK green against:

- at least **two runtimes**: Temporal **plus** our own Postgres engine;
- at least **two buses**: the Postgres outbox relay **plus** in-memory;
- **Kafka via Testcontainers nightly**.

This keeps the non-Temporal path from rotting. **A new adapter is accepted only when the TCK is green.**

In `v_sketch`, the own Postgres engine is specified but not yet built; the matrix becomes mandatory with `v0.1`.

## 4. Capability flags

Ports expose the lowest common denominator. Extra features (versioning, search attributes, child flows, fairness, deep links) are declared capabilities that the domain queries through `EngineCapabilities`. Each capability has a defined degradation path, for example:

| Capability | Degradation when unsupported |
| :--- | :--- |
| `SEARCH_ATTRIBUTES` | Filter on our own ExecutionHistory read model |
| `CHILD_FLOWS` | Parent starts the child through `FlowRuntimePort` and correlates by event |
| `DEEP_LINKS` | AOUI shows no engine link |
| `FAIRNESS` | Priority plus FIFO within the queue, reported as degraded |
| `VERSIONING` | Pin executions to the definition version they started with |

## 5. Our ExecutionHistory is the source of truth

- Our **ExecutionHistory** is an event log in Postgres, stored as CloudEvents with payloads governed by the schema registry.
- The **Temporal history is a projection** into our log, mapped by the Temporal adapter.
- **Engine migration means replaying our log** into the target engine's state, not exporting engine-specific history.
- **Cutover strategy:** new flow definition versions start on the new engine while in-flight runs finish on the old one, **routed by flow definition version**, with an **epoch bump at cutover** so writes from the old engine after cutover are fenced.

## 6. Versioned contracts

- Port APIs use **semantic versioning**.
- **Serverless Workflow DSL definitions are versioned** and engine-independent.
- Event schemas are **compatibility-checked in CI**.

## 7. ADRs record exit cost and reversal

Every ADR records the **exit cost** of the decision and a **reversal plan**. See ADR-0001 and ADR-0002.
