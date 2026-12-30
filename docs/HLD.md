# High-Level Design (HLD): Engine-Agnostic Flow Engine

**Stage:** `v_sketch`

## 1. Problem Statement

The owner wants a UI-driven designer and runtime to create **workflows** (multi-step flows) and **standalone jobs** (single durable activities), visualized in **AOUI** and, while Temporal is the engine, in the Temporal Web UI. The hard requirement is **no coupling to Temporal**: the engine must be replaceable by another technology or by the planned own Java-based orchestrator.

The design is a **reverse-engineered, engine-neutral concept model**: it copies the semantics of durable jobs and flows (see [CONCEPTS.md](CONCEPTS.md)), not Temporal's API.

## 2. Design Principles

1. **Hexagonal architecture (ports and adapters).** Domain and application code depend on ports only. Adapters implement ports.
2. **DDD bounded contexts** with explicit context boundaries and published events.
3. **EDA choreography.** Contexts react to domain events (CloudEvents) delivered through a transactional outbox; no central scheduler releases work by polling queues on a timer as the coordination mechanism.
4. **Lowest common denominator ports.** A port operation exists only if every supported engine can implement it. Engine-specific features (versioning, search attributes, child flows) are declared through **capability flags** and used only when the active adapter supports them.
5. **Semantics over API.** Names, states and error types are ours; adapters translate.
6. **Plain Java handlers.** Steps and jobs are plain Java classes with no engine imports.
7. **Verifiable decoupling.** ArchUnit rule and shared contract TCK (section 9).
8. **No new runtime dependency.** Java 25, Spring Boot 4.x, Spring AI, PostgreSQL. No broker, no Redis.

## 3. System Context

```mermaid
flowchart LR
    Owner[Owner / operator] --> AOUI[AOUI designer and views]
    AOUI -->|REST + SSE, engine-neutral API| API[Flow Engine API]
    TG[Telegram /status] --> OPS[Ops Insight surfaces]
    MCP[MCP clients] --> OPS
    AOUI --> OPS
    API --> APP[Application services and domain]
    OPS --> APP
    APP --> PORTS{{Ports}}
    PORTS --> TA[Temporal adapter]
    PORTS --> MA[In-memory adapter]
    PORTS --> JA[Own Java engine adapter on Postgres]
    TA --> TS[(Temporal Server)]
    TS -.->|optional deep links| TUI[Temporal Web UI]
    JA --> PG[(PostgreSQL)]
    APP --> PG
```

AOUI talks **only** to the Flow Engine REST/SSE API and the engine-neutral event model. It never calls Temporal directly. The Temporal Web UI is an extra view offered through deep links while the Temporal adapter is active; when the engine changes, AOUI keeps working unchanged.

## 4. Hexagonal View

```mermaid
flowchart TB
    subgraph Driving adapters
        REST[REST controllers]
        SSE[SSE event streams]
        MCPS[MCP server]
        TGS[/status command/]
    end
    subgraph Application
        DEF[Definitions]
        RUN[Runtime]
        JOB[Jobs]
        SCH[Scheduling]
        HIS[History]
        AGT[Agent Session]
        OPS[Ops Insight]
        KNW[Knowledge]
    end
    subgraph Domain
        DSL[Engine-neutral DSL model]
        HND[Plain Java step and job handlers]
        EVT[Domain events - CloudEvents]
    end
    subgraph Ports
        P1[FlowRuntimePort]
        P2[JobPort]
        P3[SchedulePort]
        P4[ExecutionHistoryPort]
        P5[AgentSessionPort]
        P6[OpsInsightPort]
        P7[KnowledgePort]
        P8[EngineCapabilities]
    end
    subgraph Driven adapters
        T[adapter-temporal]
        M[adapter-inmemory]
        J[adapter-java-engine - placeholder]
        ST[(Definition, outbox and read-model store)]
    end
    REST --> Application
    SSE --> Application
    MCPS --> OPS
    TGS --> OPS
    Application --> Domain
    Application --> Ports
    P1 & P2 & P3 & P4 & P5 & P6 --> T
    P1 & P2 & P3 & P4 & P5 & P6 --> M
    P1 & P2 & P3 & P4 & P5 & P6 --> J
```

Dependency rule: arrows point inward. `io.temporal` may appear only inside `adapter-temporal`.

## 5. Bounded Contexts

| Context | Responsibility | Main ports | Priority |
| :--- | :--- | :--- | :--- |
| **Definitions** | Engine-neutral flow and job definitions, validation, versions, publication from the AOUI designer | — (own store) | MVP |
| **Runtime** | Flow + Step execution, Signal, Update, DurableTimer, AwaitApproval, cancel, child flows | `FlowRuntimePort` | MVP |
| **Jobs** | Standalone jobs: queues, retries, dedupe, fairness, heartbeats, leases, timeouts | `JobPort` | MVP |
| **Scheduling** | Recurring and delayed starts of flows and jobs | `SchedulePort` | MVP |
| **History** | Engine-neutral execution events and read models for visualization | `ExecutionHistoryPort` | MVP |
| **Ops Insight** | Read-only detection of stuck executions, failures, unhealthy queues; audit; allow-list | `OpsInsightPort` | **Top priority** |
| **Agent Session** | Durable agent sessions as a flow type | `AgentSessionPort` | After MVP core |
| **Knowledge** | Versioned knowledge packs attached to orders | `KnowledgePort` | After MVP core |

```mermaid
flowchart LR
    DEF[Definitions] -- DefinitionPublished --> RUN[Runtime]
    DEF -- DefinitionPublished --> JOB[Jobs]
    SCH[Scheduling] -- ScheduleFired --> RUN
    SCH -- ScheduleFired --> JOB
    RUN -- StepDispatched --> JOB
    JOB -- JobCompleted / JobFailed --> RUN
    RUN -- ExecutionEvents --> HIS[History]
    JOB -- ExecutionEvents --> HIS
    AGT[Agent Session] -- TurnEvents --> HIS
    HIS -- ExecutionEvents --> OPS[Ops Insight]
    KNW[Knowledge] -. context packs .-> ORD[Orchestrator orders]
    HIS -- SSE --> AOUI[AOUI]
```

### 5.1 Ops Insight is the top-priority context

Today, stalled work has repeatedly been noticed by the owner before the system noticed it. Ops Insight exists to reverse that: it detects executions that make no progress, queues with backlog and no active pollers, and failures in a time window, and reports them through the AOUI API, the Telegram `/status` command and an MCP server, so stalls are found by the system first. It is read-only by default, writes an audit record per call and only reads allow-listed scopes. It is therefore planned as the first vertical slice of `v0.1`, ahead of the designer.

### 5.2 Concept-only borrowings

- **Agent Session** borrows concepts from the Temporal Agent Kit (formerly `temporal-agent-harness`), which is **experimental**: an agent is a workflow, with durable turns, tool-approval policies, a structured event stream, sub-agents and a session UI. Only the semantics are borrowed.
- **Ops Insight** borrows concepts from `temporal-mcp`, which is **pre-release**: read-only by default, an audit record per call, and a namespace allow-list. Only the semantics are borrowed.
- **Knowledge Pack** borrows the idea of versioned agent skills from Temporal's skills (developer, ops, serverless, cloud).
- No source code or API shape from these projects is copied, and none of them becomes a runtime dependency.

### 5.3 Scope of the decoupling

The agent-session decoupling, and this design as a whole, applies to the **Java rewrite** of the orchestrator family. It **does not touch the current Python chiefs**. The current Python orchestrator is **not retrofitted**; this product is the foundation of the planned Java/Spring rewrite.

## 6. Domain: Engine-Neutral Flow DSL

- The DSL is based on the **CNCF Serverless Workflow specification** (vendor-neutral), serialized as JSON or YAML, and produced by the AOUI designer (form, JSON/YAML editor or visual canvas).
- A definition declares: `document` (name, version), `steps` (handler name, input mapping, RetryPolicy, Timeouts), control steps (`switch`, `fork`, `await` for Signal/AwaitApproval, `wait` for DurableTimer), `subflow` (child flow), and error handling.
- Definitions are validated against the handler registry: unknown handler names are rejected at publication, not at run time.
- Definitions are versioned and immutable once published; running executions stay on the version they started with.

## 7. Ports

| Port | Operations | Notes |
| :--- | :--- | :--- |
| `FlowRuntimePort` | `start`, `signal`, `update`, `query`, `cancel` | Update is validated and synchronous |
| `JobPort` | `submit`, `describe`, `result`, `cancel`, `heartbeat` (worker side) | Standalone single-step durable job with retries and an idempotency key (JobId) |
| `SchedulePort` | `create`, `pause`, `resume`, `delete`, `describe` | Starts flows or jobs |
| `ExecutionHistoryPort` | `history`, `list`, `subscribe` | Engine-neutral execution events (CloudEvents) for visualization |
| `AgentSessionPort` | `open`, `send`, `approve`, `events`, `close` | AgentSession as a flow type |
| `OpsInsightPort` | `stuckExecutions`, `failuresInWindow`, `queueHealth`, `executionHistory`, `readableScopes` | Read-only |
| `KnowledgePort` | `packs`, `pack`, `contextFor` | Versioned packs |
| `EventBusPort` | publish, subscribe | Outbox relay, in-memory or Kafka adapter |
| `CachePort`, `RateLimitPort` | cache get/put/evict; rate-limit check | Optional Redis adapters only |
| `LeasePort` | acquire, renew, release, currentEpoch | Epoch fencing for leases, ownership, leader, deploy lock |
| `SchemaRegistryPort` | register, get, checkCompatibility | Versioned event payload schemas |
| `EngineCapabilities` | `supports(Capability)`, `deepLinks` | Capability flags: versioning, search attributes, child flows, fairness, standalone jobs, deep links |

## 8. Adapters

| Adapter | Status | How it implements the semantics |
| :--- | :--- | :--- |
| **Temporal adapter** | First production adapter | One **dynamic interpreter workflow** executes the DSL deterministically (pattern of the DSL and dynamic workflow samples in `temporalio/samples-java`); steps run as activities by handler name; jobs map to **Temporal Standalone Activities** through `ActivityClient` (Java SDK 1.42.0 contains `ActivityClient`; Standalone Activities require Temporal Server 1.32.0 or later, and the deployed server is 1.33.0); schedules map to Temporal Schedules; history maps from Event History and Visibility; optional deep links point to the Temporal Web UI |
| **In-memory adapter** | Tests and contract proof | All ports in memory with a controllable clock; proves the ports work without Temporal; runs the TCK in unit tests |
| **Own Java engine adapter** | Placeholder in `v_sketch`, target of the Java rewrite | PostgreSQL only: job rows with queue column, `LISTEN`/`NOTIFY`, `FOR UPDATE SKIP LOCKED`, leases and checkpoints, timers table, event-sourced step state machine (not code replay), SSE |

## 9. Decoupling Guarantees

1. **ArchUnit rule:** no class outside `io.flowengine.adapter.temporal..` may depend on `io.temporal..`. The rule runs in CI and fails the build.
2. **Contract TCK:** one shared suite (`features/tck_contract.feature`) that every adapter must pass, including the in-memory adapter, the Temporal adapter and later the own Java engine.
3. **In-memory adapter** as executable proof that the domain runs without any engine.
4. **AOUI isolation:** AOUI depends only on the OpenAPI contract of the Flow Engine API and the CloudEvents schemas.
5. **Capability flags** keep engine-specific behavior out of the domain.

## 10. Events (EDA / choreography)

Events are CloudEvents 1.0 with `source` = producing context, `type` = `io.flowengine.<context>.<event>.v1`, `subject` = execution or job id.

| Event | Producer | Consumers |
| :--- | :--- | :--- |
| `DefinitionPublished` | Definitions | Runtime, Jobs, AOUI |
| `FlowStarted`, `StepCompleted`, `StepFailed`, `FlowCompleted`, `FlowFailed`, `FlowCancelled` | Runtime | History, Ops Insight, AOUI |
| `SignalReceived`, `UpdateApplied`, `TimerFired`, `ApprovalDecided` | Runtime | History, AOUI |
| `JobSubmitted`, `JobStarted`, `JobHeartbeat`, `JobRetried`, `JobCompleted`, `JobFailed`, `JobTimedOut`, `JobLeaseExpired` | Jobs | Runtime, History, Ops Insight |
| `ScheduleFired` | Scheduling | Runtime, Jobs |
| `AgentEvent` (`message`, `tool_call`, `subagent`, `state`) | Agent Session | History, AOUI |
| `ExecutionStuckDetected`, `QueueUnhealthyDetected` | Ops Insight | AOUI, Telegram notifier |

Events are written to the outbox in the same transaction as the state change and published at least once; consumers are idempotent by event id.

## 11. AOUI Integration

- **Designer:** create and edit flow definitions and standalone job templates; validate; publish.
- **Run views:** list and detail of flow executions, jobs and agent sessions; step timeline; retries and attempts; checkpoints; approvals waiting for a human.
- **Ops views:** stuck executions with reason, failures in window, queue health.
- **Transport:** REST for commands and queries, SSE for live updates, both served by this product.
- **Deep links:** when `EngineCapabilities.deepLinks` is supported, AOUI shows a link to the Temporal Web UI for the same execution.

## 12. Trade-offs

- **Lowest common denominator.** Ports expose only what every engine can do. Temporal-specific features are available only behind capability flags and only when the Temporal adapter is active. Code that needs them must check the flag and degrade gracefully.
- **Double mapping cost.** Each adapter translates neutral states and errors; the TCK keeps the translations honest.
- **Own engine must rebuild semantics** that Temporal provides (leases, timers, fairness), which is real engineering effort, measured in [COSMIC_CFP.md](COSMIC_CFP.md).
- **No retrofit of the Python orchestrator.** The current Python orchestrator is deeply bound to Temporal, including version patches inside workflow code. Retrofitting it would be costly and risky. This design is the foundation of the planned Java/Spring rewrite instead.

## 13. Cross-Cutting Principles

IDEM, AUTHZ-as-resource and EPOCH/fencing apply to every context and adapter; see [PRINCIPLES.md](PRINCIPLES.md).

## 14. Eventing and Cache Readiness

Domain events leave through the transactional outbox and are relayed by EventBusPort: in-memory, the Postgres outbox relay (default, no broker) or Kafka 4 KRaft. Redis is allowed only behind CachePort and RateLimitPort and never holds leases or ownership. See [EVENTING.md](EVENTING.md).

## 15. Context Map and Repository Placement

See [ADR-0001](adr/ADR-0001-context-map-and-repository-placement.md).

## 16. Evolvability: No Hard Infrastructure Dependency

Temporal, Kafka and Redis are never hard dependencies. Every infrastructure concern sits behind a port (FlowRuntimePort, JobPort, SchedulePort, ExecutionHistoryPort, EventBusPort, LeasePort with epoch fencing, CachePort, RateLimitPort, SchemaRegistryPort), and each adapter is its own Maven module and Spring Boot starter, so swapping is a dependency plus config profile change, never a domain code change. CI fitness functions (ArchUnit and dependency analysis) keep engine, Kafka and Redis clients inside their adapter modules. From v0.1 the shared TCK always runs green in CI against at least two runtimes (Temporal plus our own Postgres engine) and two buses (outbox plus in-memory; Kafka via Testcontainers nightly), and a new adapter is accepted only when the TCK is green. Our own ExecutionHistory in Postgres is the source of truth and the Temporal history is a projection; engine migration replays our log, and cutover routes by flow definition version with an epoch bump. See [EVOLVABILITY.md](EVOLVABILITY.md) and [ADR-0002](adr/ADR-0002-evolvability-and-infrastructure-ports.md).

## 17. References

- [temporalio/samples-java](https://github.com/temporalio/samples-java): `dsl` sample (a JSON flow definition interpreted by one workflow that calls activities by name), `hello/HelloDynamic` (dynamic workflow), `standaloneactivities` sample.
- Temporal Java SDK 1.42.0: `io.temporal.client.ActivityClient` (`start`, `execute`, `getHandle`, `listExecutions`) and `StartActivityOptions` (id, task queue, conflict and reuse policies, priority, retry options, the four timeouts, start delay) confirm Java SDK support for Standalone Activities.
- [Standalone Activity](https://docs.temporal.io/standalone-activity), [Job queues](https://docs.temporal.io/evaluate/development-production-features/job-queue).
