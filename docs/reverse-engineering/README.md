# Temporal Reverse Engineering & Open-System Portability Study

**Stage:** `v_sketch` (build-time study)  
**Golden Principle (`RULE-OPEN-01`):** Stay both Temporal-compatible and decoupled from Temporal, able to run as an open system on PostgreSQL, MongoDB, distributed Kafka (4.x KRaft), and Redis.

## Documents in This Study

1. **[TEMPORAL-REVERSE-ENGINEERING.md](TEMPORAL-REVERSE-ENGINEERING.md)** — Component-by-component model of Temporal Server (Frontend, History, Matching, Internal Worker, Persistence, Visibility), SDK model (commands/events, deterministic replay, activities, heartbeats, local activities, versioning), Client API, and Durable AI / MCP, with explicit semantic guarantees and port invariants.
2. **[OPEN-SYSTEM-MAPPING.md](OPEN-SYSTEM-MAPPING.md)** — Backend role governance (allowed vs. forbidden roles), reference topologies, Temporal `RangeID` vs. `RULE-EPOCH-01`, full capability matrix across Temporal, PostgreSQL, MongoDB, Kafka 4.x KRaft, and Redis, and Kafka vs. Matching trade-offs.
3. **[DESIGN-PATTERNS-MAPPING.md](DESIGN-PATTERNS-MAPPING.md)** — All 33 patterns from `docs.temporal.io/design-patterns` plus Schedules and Durable AI / MCP mapped to CNCF Serverless Workflow DSL, our ports/capability flags, and every backend combination.
4. **[COMPATIBILITY-LEVELS.md](COMPATIBILITY-LEVELS.md)** — ADR-0003 evaluating L1–L4 with ISO 19761 / COSMIC Function Point breakdowns, exit costs, and recommendation (**L1 + L2** now; L3 and L4 out of scope).
5. **[TCK-ADDITIONS.md](TCK-ADDITIONS.md)** & **[`features/temporal_compatibility_tck.feature`](../../features/temporal_compatibility_tck.feature)** — Executable Gherkin scenarios for every semantic guarantee tagged with required backends and capabilities.
6. **[MONGO-REDIS-GAPS.md](MONGO-REDIS-GAPS.md)** — Concrete gap analysis of the current `flow-engine-port` `v_sketch` for MongoDB and Redis, with proposed Java 25 port interfaces and ArchUnit guardrails.
