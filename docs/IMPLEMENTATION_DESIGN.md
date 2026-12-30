# Implementation Design

**Stage:** `v_sketch`

## 1. Module Layout (Maven multi-module, Java 25)

```
flow-engine-port/
├── flow-engine-bom/                 pinned dependency versions and BOM imports
├── flow-engine-domain/              DSL model, value objects, domain events, handler SPIs (no Spring, no engine)
├── flow-engine-ports/               port interfaces and capability flags (depends on domain only)
├── flow-engine-application/         use cases, choreography handlers, definition store, outbox
├── flow-engine-api/                 REST + SSE controllers, OpenAPI contract, CloudEvents serialization
├── flow-engine-ops-surfaces/        thin inbound adapters: MCP server, AOUI ops API, Telegram /status
├── flow-engine-adapter-temporal/    Temporal adapter (the ONLY module allowed to depend on io.temporal)
├── flow-engine-adapter-inmemory/    in-memory adapter for tests and contract proof
├── flow-engine-adapter-java-engine/ placeholder for the own Java engine on Postgres (may move to its own repo later)
├── flow-engine-tck/                 shared contract TCK (Cucumber) run by every adapter
├── flow-engine-architecture-tests/  ArchUnit rules
└── flow-engine-app/                 Spring Boot assembly; selects the adapter by configuration
```

Repository placement of contexts and surfaces follows [ADR-0001](adr/ADR-0001-context-map-and-repository-placement.md).

## 2. Packages

| Module | Package | Contents |
| :--- | :--- | :--- |
| domain | `io.flowengine.domain.definition` | `FlowDefinition`, `StepDefinition`, `JobTemplate`, DSL validation |
| domain | `io.flowengine.domain.job` | `JobId`, `RetryPolicy`, `JobTimeouts`, `ConflictPolicy`, `ReusePolicy`, `Priority`, `Fairness`, `Checkpoint` |
| domain | `io.flowengine.domain.runtime` | `FlowExecution`, `StepState`, `Signal`, `Update`, `DurableTimer`, `Approval` |
| domain | `io.flowengine.domain.handler` | `StepHandler`, `JobHandler`, `HandlerContext` (plain Java SPI) |
| domain | `io.flowengine.domain.event` | `ExecutionEvent`, `AgentEvent` as CloudEvents envelopes |
| domain | `io.flowengine.domain.agent` | `AgentSession`, `Turn`, `ToolPolicy`, `SubAgent` |
| domain | `io.flowengine.domain.ops` | `StuckExecution`, `StuckReason`, `QueueHealth`, `FailureSummary` |
| ports | `io.flowengine.ports` | port interfaces, `EngineCapabilities`, `Capability` |
| application | `io.flowengine.application.<context>` | use cases per bounded context |
| adapter temporal | `io.flowengine.adapter.temporal` | interpreter workflow, activity bridge, standalone activity client, history mapper, ops reader |
| adapter inmemory | `io.flowengine.adapter.inmemory` | in-memory implementations with controllable clock |
| adapter java engine | `io.flowengine.adapter.javaengine` | placeholder |

## 3. Port Signatures (sketch)

```java
package io.flowengine.ports;

public interface FlowRuntimePort {
    FlowHandle start(StartFlowCommand command);          // definition id + version, input, idempotency key
    void signal(FlowId flowId, Signal signal);            // asynchronous
    UpdateResult update(FlowId flowId, Update update);    // validated, synchronous; rejects invalid updates
    FlowState query(FlowId flowId, Query query);
    void cancel(FlowId flowId, String reason);
}

public interface JobPort {
    JobHandle submit(SubmitJobCommand command);          // JobId, queue, handler, input, RetryPolicy, Timeouts,
                                                         // ConflictPolicy, ReusePolicy, priority, fairness, start delay
    JobDescription describe(JobId jobId);
    JobResult result(JobId jobId, Duration wait);
    void cancel(JobId jobId, String reason);
}

public interface SchedulePort {
    ScheduleId create(ScheduleDefinition definition);    // cron or interval or one-shot; target flow or job
    void pause(ScheduleId id);
    void resume(ScheduleId id);
    void delete(ScheduleId id);
    ScheduleDescription describe(ScheduleId id);
}

public interface ExecutionHistoryPort {
    List<ExecutionEvent> history(ExecutionId id, long afterSequence);
    Page<ExecutionSummary> list(ExecutionFilter filter, PageRequest page);
    Subscription subscribe(ExecutionFilter filter, EventListener listener);
}

public interface AgentSessionPort {
    SessionId open(OpenSessionCommand command);
    TurnHandle send(SessionId id, TurnInput input);
    void approve(SessionId id, ApprovalId approvalId, ApprovalDecision decision);
    Subscription events(SessionId id, long afterSequence, AgentEventListener listener);
    void close(SessionId id, String reason);
}

public interface OpsInsightPort {                         // read-only
    List<StuckExecution> stuckExecutions(Scope scope, StuckReason reason);   // reason nullable = all
    List<FailureSummary> failuresInWindow(Scope scope, Instant from, Instant to);
    List<QueueHealth> queueHealth(Scope scope);          // active pollers, backlog, oldest ready age
    List<ExecutionEvent> executionHistory(Scope scope, ExecutionId id);
    List<Scope> readableScopes();
}

public interface KnowledgePort {
    List<KnowledgePackRef> packs();
    KnowledgePack pack(String name, String version);
    List<KnowledgePack> contextFor(String adapter, String orderKind);
}

public interface EngineCapabilities {
    String engineName();
    boolean supports(Capability capability);
    Optional<URI> deepLink(ExecutionId id);               // Temporal Web UI link only when supported
}

public enum Capability { VERSIONING, SEARCH_ATTRIBUTES, CHILD_FLOWS, FAIRNESS, STANDALONE_JOBS, DEEP_LINKS, UPDATES }
```

Handler SPI (plain Java, no engine imports):

```java
package io.flowengine.domain.handler;

public interface JobHandler<I, O> {
    String name();
    O handle(I input, HandlerContext context);           // same implementation runs as a job or as a step
}

public interface HandlerContext {
    String idempotencyKey();                             // JobId, or flow id + step id
    int attempt();
    Optional<Checkpoint> lastCheckpoint();               // resume point after a lost heartbeat
    void heartbeat(Checkpoint checkpoint);
    boolean cancellationRequested();
}
```

## 4. Temporal Adapter

- **Interpreter workflow:** one dynamic workflow type receives `(definitionId, version, input)`, loads the immutable definition, and walks steps. It is deterministic: no wall clock, randomness or I/O except through workflow APIs; time comes from workflow time.
- **Steps:** each step is an activity invoked by handler name through an untyped activity stub, with RetryPolicy and Timeouts translated to activity options.
- **Jobs:** `JobPort.submit` calls `ActivityClient.start` with `StartActivityOptions` (id = JobId, conflict and reuse policies, priority and fairness, retry options, timeouts, start delay). The same handler implementation is registered on the worker as an activity.
- **Signals, updates, timers, approvals:** workflow signals, workflow updates with validators, workflow timers, and `await` with timeout plus approval signal.
- **History:** Event History and Visibility mapped to neutral `ExecutionEvent` CloudEvents; standalone activities mapped from describe/list.
- **Ops Insight:** read-only Temporal client (describe, history, list, `DescribeTaskQueue`). It can serve the current Python orchestrator without touching its code.
- **Deep links:** builds Temporal Web UI URLs from configured base URL, namespace and execution id.
- **Versioning:** stable patch identifiers; changes to interpreter logic are guarded so running executions replay safely.

## 5. In-Memory Adapter

Implements every port with maps and a controllable clock. Used by unit tests and by the TCK as the reference for engine-neutral behavior. Supports simulated worker crash, lost heartbeat and clock advance.

## 6. Own Java Engine on Postgres (placeholder, semantics fixed here)

Schema `flow` (Flyway migrations):

| Table | Purpose | Key columns |
| :--- | :--- | :--- |
| `definitions` | Immutable published definitions | `definition_id`, `version`, `body jsonb`, `published_at` |
| `jobs` | Jobs and step attempts | `id`, `job_id`, `queue`, `handler`, `input jsonb`, `state`, `attempt`, `retry_policy jsonb`, `next_run_at`, `priority`, `fairness_key`, `fairness_weight`, `lease_owner`, `lease_expires_at`, `heartbeat_at`, `checkpoint jsonb`, timeout deadlines, `idempotency_key` |
| `fairness_state` | Weighted round-robin cursor per queue | `queue`, `fairness_key`, `deficit`, `last_dispatched_at` |
| `workers` | Poller liveness for queue health | `worker_id`, `queue`, `last_poll_at` |
| `flow_executions` | Flow state snapshot | `flow_id`, `definition_id`, `version`, `state`, `last_sequence` |
| `flow_events` | Append-only event source | `flow_id`, `sequence`, `type`, `data jsonb` |
| `timers` | Durable timers and approval deadlines | `timer_id`, `flow_id`, `due_at`, `kind`, `fired_at` |
| `approvals` | AwaitApproval | `approval_id`, `flow_id`, `state`, `expires_at` |
| `schedules` | Schedules | `schedule_id`, `spec`, `target`, `next_fire_at`, `paused` |
| `execution_events` | Neutral history and outbox | `sequence`, `execution_id`, `cloudevent jsonb`, `published_at` |
| `agent_sessions`, `agent_turns`, `agent_events` | Agent sessions | session, turn markers, AgentEvent CloudEvents |
| `idempotency_records` | IDEM: key, payload hash, original result | `scope`, `idempotency_key`, `payload_hash`, `result jsonb`, `expires_at` |
| `authz_policies`, `authz_audit` | AUTHZ policy as data and decision audit | principal/role, action, resource pattern, effect, policy version |
| `leases` / epoch columns | EPOCH fencing for ownership, leader, deploy lock, config generation | `resource`, `owner`, `epoch` (monotonic) |
| `event_inbox` | Idempotent consumers keyed by event id | `consumer_group`, `event_id` unique |
| `ops_audit` | Audit record per Ops Insight call | `caller`, `surface`, `operation`, `scope`, `outcome`, `latency_ms`, `at` |

Mechanics:

- **Claim:** `SELECT ... FROM jobs WHERE queue = ? AND state IN ('READY','RETRY_SCHEDULED') AND next_run_at <= now() ORDER BY priority, next_run_at FOR UPDATE SKIP LOCKED LIMIT n`, filtered by the weighted round-robin choice of fairness key.
- **Wake-up:** `NOTIFY flow_queue_<name>` after insert; workers `LISTEN` and also poll at a fallback interval.
- **Lease:** claim sets `lease_owner` and `lease_expires_at`; heartbeats extend it and store the checkpoint. A sweeper re-queues jobs whose lease expired, keeping the checkpoint.
- **Dedupe:** partial unique index on `(namespace, job_id) WHERE state NOT IN (closed states)` plus retained closed jobs for ReusePolicy.
- **Flow state:** event-sourced step state machine; state rebuilt by folding `flow_events`, never by re-executing handler code.

## 7. Fairness Algorithm (own engine)

Weighted round-robin across fairness keys with ready jobs: each key accumulates credit proportional to its `fairness_weight` (default 1) per round; the key with the highest credit and ready jobs is served and pays one unit. Within a key, strict priority order, then FIFO. A key that becomes ready is added to the rotation at the current round, so it is served within one round regardless of other keys' backlog.

## 8. API (AOUI-facing)

| Method | Path | Purpose |
| :--- | :--- | :--- |
| POST | `/api/v1/definitions` | Create or update a draft definition |
| POST | `/api/v1/definitions/{id}/validate` | Validate against schema and handler registry |
| POST | `/api/v1/definitions/{id}/publish` | Publish immutable version |
| POST | `/api/v1/flows` | Start a flow |
| POST | `/api/v1/flows/{id}/signals/{name}` | Send a signal |
| POST | `/api/v1/flows/{id}/updates/{name}` | Validated synchronous update |
| GET | `/api/v1/flows/{id}` | Query state |
| POST | `/api/v1/flows/{id}/cancel` | Cancel |
| POST | `/api/v1/jobs` | Submit a standalone job |
| GET | `/api/v1/jobs/{id}` | Describe job |
| POST | `/api/v1/jobs/{id}/cancel` | Cancel job |
| POST/GET | `/api/v1/schedules...` | Manage schedules |
| GET | `/api/v1/executions` | List executions |
| GET | `/api/v1/executions/{id}/history` | Neutral history |
| GET | `/api/v1/events/stream` | SSE stream of execution events |
| POST/GET | `/api/v1/agent-sessions...` | Agent sessions, turns, approvals, SSE events |
| GET | `/api/v1/ops/stuck`, `/ops/failures`, `/ops/queues`, `/ops/scopes` | Ops Insight (read-only) |
| GET | `/api/v1/capabilities` | Active engine and capability flags |

## 9. Contract TCK

- `flow-engine-tck` contains Cucumber steps for `features/tck_contract.feature` and an `AdapterHarness` SPI: `start()`, `stop()`, `clock()`, `simulateWorkerCrash(jobId)`, `dropHeartbeat(jobId)`, `capabilities()`.
- Each adapter module runs the TCK with its harness. Scenarios that need a capability the adapter does not declare are reported as skipped-by-capability, never silently passed.
- The Temporal adapter runs the TCK against a local Temporal test server; the own engine runs it against PostgreSQL (Testcontainers).

## 10. ArchUnit Rules

```java
noClasses().that().resideOutsideOfPackage("io.flowengine.adapter.temporal..")
    .should().dependOnClassesThat().resideInAPackage("io.temporal..");

noClasses().that().resideInAPackage("io.flowengine.domain..")
    .should().dependOnClassesThat().resideInAnyPackage("org.springframework..", "io.flowengine.adapter..");

noClasses().that().resideInAPackage("io.flowengine.domain.handler..")
    .should().dependOnClassesThat().resideInAPackage("io.flowengine.adapter..");
```

AOUI is a separate repository and is checked by its own rule: no dependency on `io.temporal..` and no engine client.

## 11. Configuration (Twelve-Factor)

`flowengine.engine=temporal|inmemory|java-engine`, engine endpoints, namespaces, queue names, retention, lease duration, heartbeat interval, fairness defaults, Ops Insight allow-list and thresholds, Temporal Web UI base URL. All from environment or configuration files; no hardcoded hosts, ports or secrets.

## 12. Cross-Cutting Ports

- **IDEM:** an idempotency interceptor on every command endpoint and port call stores key, payload hash and result in one transaction with the effect.
- **AUTHZ:** an authorization interceptor evaluates policy-as-data before use cases run; deny by default; audit every decision.
- **EPOCH:** every ownership write is conditional on the epoch (`UPDATE ... WHERE epoch = ?`); events carry the `epoch` CloudEvents extension.
- **EventBusPort, CachePort, RateLimitPort:** see [EVENTING.md](EVENTING.md).

## 13. Testing Strategy

- Unit tests for domain and policies with the in-memory adapter.
- TCK on every adapter.
- ArchUnit in CI.
- Integration tests with PostgreSQL for the own engine (later) and a Temporal test server for the Temporal adapter.
- Volume tests for the own engine: fairness under skewed multi-key load and lease expiry under mass worker loss (see [COE_THRESHOLDS.md](COE_THRESHOLDS.md)).
