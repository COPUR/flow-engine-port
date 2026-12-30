# flow-engine-port

Engine-agnostic flow engine: a UI-driven designer and runtime for **workflows** (multi-step flows) and **standalone jobs** (single durable activities), visualized in **AOUI** (the Agentive Orchestrator UI) and, while the Temporal adapter is active, also in the Temporal Web UI.

**Hard requirement from the owner:** no coupling to Temporal. The engine must be swappable for another technology or for the planned own Java-based orchestrator. Temporal is one adapter behind engine-neutral ports; the domain, the application layer and AOUI never import Temporal.

**Stack:** Java 25 (latest LTS), Spring Boot 4.2.1, Spring AI 2.1.1. Version rule: *latest stable, pinned, auto-bumped* (see [docs/VERSIONS.md](docs/VERSIONS.md)).

## Design approach: reverse-engineered, engine-neutral concepts

The design copies **semantics, not APIs or code**, from proven durable-execution and job-queue offerings, and renames every concept into an engine-neutral term owned by this product:

| Source | Status of the source | Concepts borrowed (semantics only) | Bounded context here |
| :--- | :--- | :--- | :--- |
| Temporal Standalone Activities and the job-queue model ([standalone activity](https://docs.temporal.io/standalone-activity), [job queues](https://docs.temporal.io/evaluate/development-production-features/job-queue)) | Standalone Activities: generally available | Job, JobQueue, RetryPolicy, JobId + ConflictPolicy, priority and fairness, heartbeat checkpoints, timeouts | Jobs, Runtime |
| Temporal workflows, [temporalio/samples-java](https://github.com/temporalio/samples-java) (DSL interpreter and dynamic workflow samples, `standaloneactivities` sample) | Samples | Flow + Step interpreted from a definition, signals, updates, timers | Definitions, Runtime |
| Temporal Agent Kit (formerly `temporal-agent-harness`, MIT) | **Experimental** | AgentSession, Turn, ToolPolicy, AgentEvent, SubAgent | Agent Session |
| [temporalio/temporal-mcp](https://github.com/temporalio/temporal-mcp) (MIT) | **Pre-release** | Read-only operational insight, audit record per call, namespace allow-list | Ops Insight |
| Temporal skills (developer, ops, serverless, cloud) | Published skills | Versioned knowledge attached to agent work | Knowledge Pack |

The mapping of every concept to its neutral term, the Temporal adapter and the own Java engine on Postgres is in [docs/CONCEPTS.md](docs/CONCEPTS.md).

## Lifecycle

This repository follows the three-stage autonomous solution lifecycle:

1. **`v_sketch` (this tag):** initial architectural sketch with the concept model, Gherkin scenarios, High-Level Design (HLD), implementation design, exception list, recovery and business continuity, Center of Excellence (CoE) thresholds, COSMIC size estimate and knowledge packs.
2. **`v_draft`:** the orchestrator ingests this repository as an *idea*, evaluates it through its autonomous planning and review flow, and enriches the design into `v_draft`.
3. **`v0.1`:** MVP implementation with measurable goals, driven autonomously by the orchestrator.

## Goals

- **Engine neutrality.** Hexagonal architecture (ports and adapters). The domain model, the flow DSL, step and job handlers, the application services and the AOUI-facing API depend only on ports. Engine code lives only in adapter modules.
- **One handler, two uses.** The same plain-Java handler runs as a standalone job or as a step inside a flow, with no engine imports.
- **Durable jobs with explicit semantics.** At-least-once execution by default, idempotent handlers required, deduplication by JobId, retries with backoff, heartbeats with checkpoints, timeouts, priority and fairness.
- **UI-driven creation.** Flows and standalone jobs are created from AOUI as engine-neutral definitions (JSON/YAML, or drawn visually) and executed by an interpreter, so no new code is deployed from the UI. New handler code always goes through the card and pull-request flow.
- **Visualization without engine coupling.** AOUI reads only this product's REST/SSE API and the engine-neutral execution event model (CloudEvents). The Temporal Web UI is an additional view while the Temporal adapter is active.
- **Operational insight that finds stalls first.** Ops Insight detects stuck executions, failures and unhealthy queues, read-only by default, audited, allow-listed, and exposed through an MCP server, the AOUI API and the Telegram `/status` command.
- **Durable agent sessions.** Agent sessions are a flow type with resumable turns, tool policies and human approval, sub-agents and a structured event stream.
- **No hard infrastructure dependency.** Temporal, Kafka and Redis sit behind ports and starters; swapping is a dependency plus config profile change (see [docs/EVOLVABILITY.md](docs/EVOLVABILITY.md)).
- **Verifiable decoupling.** An ArchUnit rule forbids `io.temporal` outside the Temporal adapter module; a shared contract TCK must pass on every adapter; an in-memory adapter proves the ports can be implemented without Temporal.
- **Cross-cutting principles.** Idempotency keys on every command, authorization on named resources with deny by default, and monotonic epochs for ownership (see [docs/PRINCIPLES.md](docs/PRINCIPLES.md)).
- **Event-driven choreography.** Domain events (CloudEvents) leave through a transactional outbox (EDA/DDD).

## Non-goals

- **The current Python orchestrator is not retrofitted.** It is deeply coupled to Temporal (including version patches inside workflow code). This product is the foundation of the planned Java/Spring rewrite of the orchestrator family, not a refactoring of the Python code. The agent-session decoupling applies to the Java rewrite and does not touch the current Python chiefs.
- Not a general-purpose replacement for every Temporal feature. Ports use the lowest common denominator; engine-specific features are exposed only through capability flags.
- Not a code editor: the UI composes registered handlers; it does not deploy new code.
- No new runtime dependency beyond Java, Spring and PostgreSQL. No broker, no Redis.

## Artifact Index

| Artifact | Path | Purpose |
| :--- | :--- | :--- |
| Idea manifest | [.orchestrator.yaml](.orchestrator.yaml) | Machine-readable intake metadata for GitHub-repo intake |
| Concept model | [docs/CONCEPTS.md](docs/CONCEPTS.md) | Temporal concept → neutral term (port) → Temporal adapter → own Java engine on Postgres |
| High-Level Design | [docs/HLD.md](docs/HLD.md) | Architecture, bounded contexts, ports, adapters, events, AOUI, Mermaid diagrams |
| Implementation Design | [docs/IMPLEMENTATION_DESIGN.md](docs/IMPLEMENTATION_DESIGN.md) | Modules, packages, port signatures, data model, API, TCK, ArchUnit |
| Exception List | [docs/EXCEPTIONS.md](docs/EXCEPTIONS.md) | Failure modes and deterministic handling |
| Recovery and Business Continuity | [docs/RECOVERY.md](docs/RECOVERY.md) | Restart, failover, adapter migration, EU DORA alignment |
| CoE Thresholds | [docs/COE_THRESHOLDS.md](docs/COE_THRESHOLDS.md) | Resilience, performance, I/O budgets, DORA and continuity targets |
| COSMIC Size | [docs/COSMIC_CFP.md](docs/COSMIC_CFP.md) | Functional size estimate (ISO 19761) |
| Versions | [docs/VERSIONS.md](docs/VERSIONS.md) | Version rule and exact pinned versions |
| Knowledge Packs | [knowledge/](knowledge/) | Versioned generic and adapter-specific rules attached to orchestrator orders |
| Cross-Cutting Principles | [docs/PRINCIPLES.md](docs/PRINCIPLES.md) | IDEM (idempotency keys), AUTHZ-as-resource (policy as data, deny by default, audited), EPOCH/fencing (monotonic ownership) |
| Eventing and Cache Readiness | [docs/EVENTING.md](docs/EVENTING.md) | EventBusPort (in-memory, Postgres outbox relay default, Kafka 4 KRaft), schema governance, Redis only behind CachePort and RateLimitPort |
| Architecture Decision | [docs/adr/ADR-0001-context-map-and-repository-placement.md](docs/adr/ADR-0001-context-map-and-repository-placement.md) | Context map and repository placement |
| Evolvability | [docs/EVOLVABILITY.md](docs/EVOLVABILITY.md), [docs/adr/ADR-0002-evolvability-and-infrastructure-ports.md](docs/adr/ADR-0002-evolvability-and-infrastructure-ports.md) | Temporal, Kafka and Redis never a hard dependency; ports, starters, fitness functions, TCK matrix, migration by log replay |
| Gherkin Specifications | [features/](features/) | Acceptance scenarios and the shared contract TCK |
| Build skeleton | [pom.xml](pom.xml), [flow-engine-bom/pom.xml](flow-engine-bom/pom.xml), [.github/dependabot.yml](.github/dependabot.yml), [.github/workflows/ci.yml](.github/workflows/ci.yml) | Pinned parent and BOM, Dependabot policy, CI validation |

## Bounded Contexts

1. **Definitions (`ctx-definitions`)** — engine-neutral flow and job definitions (DSL based on the CNCF Serverless Workflow specification), validation, versioning, publication from the UI designer.
2. **Runtime (`ctx-runtime`)** — Flow + Step execution as an event-sourced step state machine, Signal, Update, DurableTimer, AwaitApproval, cancellation, child flows.
3. **Jobs (`ctx-jobs`)** — standalone durable jobs: JobQueue, RetryPolicy, JobId + ConflictPolicy, priority and fairness, heartbeat checkpoints, leases, timeouts.
4. **Scheduling (`ctx-scheduling`)** — recurring and one-shot schedules that start flows or jobs.
5. **History (`ctx-history`)** — engine-neutral ExecutionHistory events (CloudEvents) and read models for visualization.
6. **Agent Session (`ctx-agent-session`)** — AgentSession as a flow type, resumable Turn, ToolPolicy + AwaitApproval, AgentEvent stream, SubAgent.
7. **Ops Insight (`ctx-ops-insight`)** — read-only operational insight: stuck executions, failures in a window, queue health, execution history, readable scopes; MCP, AOUI API and Telegram `/status`. **Top priority context.**
8. **Knowledge (`ctx-knowledge`)** — versioned knowledge packs (generic plus adapter-specific) attached to orchestrator orders as context.
