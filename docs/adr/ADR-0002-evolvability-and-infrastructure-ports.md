# ADR-0002: Evolvability and Infrastructure Ports

**Status:** Accepted
**Stage:** `v_sketch`
**Requirement:** Temporal, Kafka and Redis must never be a hard dependency; the design must stay changeable.

## Context

The product must be able to move from Temporal to another technology or to the own Java engine, and may later use Kafka or Redis, without rewriting domain code or AOUI.

## Decision

1. Every infrastructure concern sits behind a port: `FlowRuntimePort`, `JobPort`, `SchedulePort`, `ExecutionHistoryPort`, `EventBusPort`, `LeasePort` (epoch fencing), `CachePort`, `RateLimitPort`, `SchemaRegistryPort`.
2. Each adapter is its own Maven module and Spring Boot starter (`flow-runtime-temporal`, `flow-runtime-postgres`, `eventbus-outbox`, `eventbus-kafka`, `cache-redis`, ...). Swapping is a dependency plus config profile change, never a domain code change.
3. CI fitness functions: ArchUnit forbids `io.temporal`, `org.apache.kafka` and Redis client imports outside their adapter modules, plus dependency analysis.
4. The shared Gherkin TCK runs against every adapter. From `v0.1`, CI always runs it green against at least two runtimes (Temporal plus our own Postgres engine) and two buses (outbox plus in-memory; Kafka via Testcontainers nightly). A new adapter is accepted only when the TCK is green.
5. Capability flags: lowest common denominator ports; extras are declared capabilities queried by the domain, each with a defined degradation path.
6. Our own ExecutionHistory (event log in Postgres, CloudEvents plus schema registry) is the source of truth; Temporal history is a projection. Engine migration replays our log. Cutover: new flow versions start on the new engine while in-flight runs finish on the old one, routed by flow definition version, with an epoch bump at cutover.
7. Versioned contracts: port APIs use semver; DSL definitions are versioned and engine-independent; schemas are compat-checked in CI.
8. Each ADR records exit cost and a reversal plan.

## Consequences

- More modules and starters to maintain, and a larger CI matrix.
- Engine, bus and cache changes become configuration and dependency changes.
- The own Postgres engine must exist by `v0.1` so the two-runtime TCK matrix can run; its size is included in [COSMIC_CFP.md](../COSMIC_CFP.md).
- Our event log duplicates history that Temporal already stores; the cost buys engine independence and migration by replay.

## Exit cost

| Exit | Cost | Notes |
| :--- | :--- | :--- |
| Temporal → own Postgres engine | Medium | Build/finish `flow-runtime-postgres`, TCK green, replay our log, version-routed cutover with epoch bump |
| Own Postgres engine → another engine | Medium | New runtime starter plus TCK; domain unchanged |
| Outbox → Kafka | Low | Add `eventbus-kafka` starter and profile; consumers already idempotent |
| Kafka → outbox | Low | Switch profile; drain Kafka topics |
| Add or remove Redis cache/rate limit | Low | Optional starters; defaults are in-memory/Postgres |

## Reversal plan

If the port split proves too costly, adapters can be merged back into fewer modules without changing port contracts, because the domain depends only on ports. If the two-runtime CI matrix becomes too slow, the Postgres runtime TCK may move to a scheduled run, but never be removed; that change requires a new ADR.
