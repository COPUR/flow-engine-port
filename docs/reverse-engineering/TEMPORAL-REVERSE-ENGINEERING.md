# Temporal Architecture Reverse Engineering

**Stage:** `v_sketch` (build-time study)  
**Golden Principle (`RULE-OPEN-01`):** Our engine-neutral flow engine must stay **both Temporal-compatible and decoupled from Temporal**, capable of running as an open system on PostgreSQL, MongoDB, distributed Kafka (4.x KRaft), and Redis. Temporal must never be a hard dependency.  
**Stack:** Java 25, Spring Boot 4.x, Spring AI, CNCF Serverless Workflow DSL, CloudEvents + Schema Registry.

---

## 1. Purpose and Methodology

This document reverse-engineers Temporal's server architecture, SDK execution model, Client API, and Durable AI patterns from primary documentation and server architecture specifications. For every component and mechanism, it extracts:

1. **How Temporal works** (internal mechanics, state structures, protocols).
2. **Semantic guarantee Temporal provides** (the contract callers and workflows rely on).
3. **What our engine-neutral port must guarantee** (the minimal, vendor-neutral invariant required for compatibility without leaking Temporal internals).

---

## 2. Temporal Server Component Model

Temporal Server is composed of four horizontally scalable services plus two external data layers (Persistence and Visibility).

```mermaid
flowchart TB
    Client["Client Application / AOUI"]
    Worker["Worker Processes (SDK Pollers)"]

    subgraph TemporalServer["Temporal Server Cluster"]
        FE["Frontend Service<br/>(gRPC Gateway, Auth, Rate Limit, Routing)"]
        HS["History Service<br/>(Fixed Shards, Mutable State, RangeID Fencing,<br/>Transfer / Timer / Visibility / Replication Queues)"]
        MS["Matching Service<br/>(Task Queues, Partitions, Sync Match, Sticky Queues)"]
        IW["Internal Worker Service<br/>(Schedules, Batch Ops, Archival, Replication)"]
    end

    subgraph DataLayer["Data Layer"]
        DB["Persistence Store<br/>(Executions, History, Tasks, Shards, Namespaces)"]
        VIS["Visibility Store<br/>(Search Attributes, List/Count Queries)"]
    end

    Client -->|gRPC| FE
    Worker -->|Long-Poll gRPC| FE
    FE -->|Shard Hash / Ringpop| HS
    FE -->|Task Queue Partition| MS
    HS -->|Dispatch Tasks| MS
    HS -->|Atomic Tx| DB
    MS -->|Backlog / Poller State| DB
    HS -->|Async Visibility Tasks| VIS
    IW -->|System Workflows| FE
```

### 2.1 Frontend Service

**Mechanics:**
- Stateless gRPC gateway exposing `WorkflowService`, `OperatorService`, and `AdminService`.
- Performs TLS termination, authentication/authorization interception, namespace validation, per-namespace rate limiting, and request routing.
- Uses cluster membership (Ringpop consistent hashing) to route execution RPCs to the owning History shard and poll/dispatch RPCs to the owning Matching partition.

**Temporal Semantic Guarantee:**
- Single logical entry point with namespace isolation, request validation, rate-limit backpressure, and transparent routing to the owning shard/partition.

**Our Port Guarantee:**
- Enforced **above the ports** in the Flow Engine API and application services (never delegated to the runtime as policy authority):
  - `RULE-AUTHZ-RES-01`: RBAC-as-resource, policy-as-data, deny-by-default, audited on every call (`flow:<def>`, `job:<queue>/<handler>`, `tool:<name>`, `approval:<id>`, `family:<name>`).
  - `RULE-IDEM-01`: Idempotency key + payload-hash verification before any port invocation (`IdempotencyConflict` on payload mismatch).
  - `RateLimitPort`: Caller/namespace/tenant rate limiting independent of Temporal's frontend quota.

---

### 2.2 History Service

**Mechanics:**
- **Fixed History Shards:** Workflow executions are partitioned across a fixed number of shards chosen at cluster creation. A `ShardController` assigns shard ownership across History hosts via Ringpop membership.
- **`RangeID` Ownership Fencing:** Each shard holds a monotonically increasing `RangeID` stored in persistence. Whenever a new host acquires a shard, it increments `RangeID`. Every conditional write to shard state includes `WHERE range_id = :expected`. A zombie host with a stale `RangeID` fails persistence writes and immediately drops the shard.
- **Mutable State:** A compact summary of the active execution (in-flight activities, pending timers, child workflows, signal buffers, version markers) cached in memory and persisted in a single row/document alongside the append-only History Event log so incoming RPCs do not replay full history on the server.
- **Atomic State Transition:** Every input (Client RPC, Worker task completion, Timer fire, Cross-workflow signal/child event) executes an atomic persistence transaction that writes:
  1. Updated **Mutable State** (with optimistic concurrency / `RangeID` check),
  2. New **History Events** (append-only, monotonically numbered `event_id`), and
  3. Internal **Queue Tasks** (Transfer, Timer, Visibility, Replication).

```mermaid
sequenceDiagram
    participant Caller as Input (RPC / Worker / Timer)
    participant Shard as History Shard (owns RangeID=N)
    participant Store as Persistence Store
    participant Q as Internal Queues (Transfer/Timer/Visibility)

    Caller->>Shard: Apply state transition
    Shard->>Shard: Validate against Mutable State
    Shard->>Store: Atomic Tx: update Mutable State + append History Events + insert Queue Tasks (IF range_id == N AND version == V)
    alt Stale RangeID or Version Conflict
        Store-->>Shard: ConditionalWriteFailed
        Shard-->>Caller: Reload / Step Down Shard
    else Committed
        Store-->>Shard: OK
        Shard-->>Caller: Ack
        Shard->>Q: Wake async queue processors
    end
```

- **Internal Queues per Shard:**
  - **Transfer Queue:** Immediate asynchronous side effects (push Workflow/Activity task to Matching, start child workflow, signal external workflow, close execution).
  - **Timer Queue:** Durable time-ordered tasks (user `sleep()`, `SCHEDULE_TO_START`, `START_TO_CLOSE`, `SCHEDULE_TO_CLOSE`, `HEARTBEAT` timeouts, activity retry backoff). Note: activity retry timers dispatch directly to Matching without appending redundant history events per failed attempt.
  - **Visibility Queue:** Asynchronously updates the Visibility store with execution status and custom Search Attributes.
  - **Replication Queue:** Cross-cluster active-passive/active-active replication events (multi-region clusters).

**Temporal Semantic Guarantee:**
- Linearizable, single-writer state transitions per workflow execution.
- Crash-safe atomicity between state update, event recording, and downstream task creation (no lost wakeups, no orphan tasks).
- Split-brain prevention via `RangeID` fencing.
- Durable timers surviving server restarts.

**Our Port Guarantee:**
- `FlowRuntimePort` + `ExecutionHistoryPort` + `LeasePort`:
  - Every execution state transition is atomic with its event-log append and outbox/task enqueue (transactional outbox).
  - `RULE-EPOCH-01`: Every shard/partition/execution lease carries a monotonic `epoch`; storage unconditionally rejects writes with `epoch < current_epoch`.
  - Our own `ExecutionHistoryPort` (CloudEvents + Schema Registry) is the **system of record**; Temporal's internal history is a projection.
  - Durable timers survive runtime restarts and fire at-least-once with idempotent state application.

---

### 2.3 Matching Service

**Mechanics:**
- Manages named **Task Queues** for Workflow Tasks and Activity Tasks.
- **Task Queue Partitions:** Splits a Task Queue into partitions (default 4) for throughput. Partitions form a forwarding tree rooted at partition 0: when a child partition has an idle poller or an unpolled backlog, it forwards the poller or task up to its parent partition so low-traffic queues do not strand tasks.
- **Sync Match vs. Async Match:** When a Worker is already long-polling, Matching hands the task directly to the poller in memory (**sync match**) without persisting the task to the Matching backlog table. If no poller is waiting, the task is persisted (**async match**) and delivered when a poller arrives.
- **Sticky Queues:** Workers cache Workflow Execution replay state in memory and register a worker-specific sticky Task Queue. History attempts to dispatch subsequent Workflow Tasks to the sticky queue first (with a short `ScheduleToStart` timeout, e.g., 5 s); if the worker died or evicted the cache, History falls back to the normal Task Queue and any worker replays from event 1.
- **QoS:** Supports Task Queue rate limits (tasks/sec), Priority levels, and Fairness keys/weights to prevent noisy-neighbor starvation.

**Temporal Semantic Guarantee:**
- Pull-based work distribution with backpressure (workers only poll when they have capacity).
- Zero-waste low-latency dispatch when pollers are waiting (sync match), durable queueing when workers are offline (async match).
- Worker affinity as an optimization only—loss of a sticky worker never corrupts correctness.
- Priority ordering within fairness guarantees (no key starvation).

**Our Port Guarantee:**
- `JobPort` and `FlowRuntimePort`:
  - Named queues with pull-based leasing and explicit worker concurrency control.
  - Durable queueing when no worker is connected; low-latency wakeup (e.g., `LISTEN/NOTIFY`, Change Streams, Kafka push, or Redis Streams hint) is a performance optimization, never a durability requirement.
  - Sticky execution is an optional capability flag (`STICKY_CACHE`); loss of worker memory must fall back cleanly to event-sourced state rebuild.
  - Priority and weighted fairness rotation (`FAIRNESS_DISPATCH`) guaranteed by the TCK so a busy key cannot starve a quiet key.

---

### 2.4 Internal Worker Service

**Mechanics:**
- Runs Temporal's own system workflows (Schedules, Batch operations, Archival, Namespace replication, History scavenger) on internal task queues using the same durable-execution machinery.

**Temporal Semantic Guarantee:**
- Cron/interval Schedules with overlap policies (`SKIP`, `BUFFER_ONE`, `BUFFER_ALL`, `CANCEL_OTHER`, `TERMINATE_OTHER`, `ALLOW_ALL`), jitter, pause/unpause, backfill, and catchup windows.
- Durable batch signal/cancel/terminate over Visibility query results.

**Our Port Guarantee:**
- `SchedulePort`: Durable schedule definitions supporting cron/interval, timezone, jitter, pause/resume, backfill, and explicit overlap policies (`SKIP`, `BUFFER_ONE`, `ALLOW_ALL`, `CANCEL_OTHER`).
- Batch operations execute as durable jobs/flows over `OpsInsightPort` / visibility queries with `RULE-AUTHZ-RES-01` enforcement and audit logging.

---

### 2.5 Persistence and Visibility

**Mechanics:**
- **Persistence:** Stores Shards (`RangeID`), Executions (Mutable State), History Events (append-only), Tasks (Transfer/Timer/Matching backlog), and Namespace metadata. Requires single-row/single-partition conditional writes (CAS) and atomic multi-record transactions within a shard.
- **Visibility:** Separate read-optimized index (PostgreSQL/MySQL SQL Visibility since Temporal 1.20+, or Elasticsearch/OpenSearch at high scale) updated asynchronously via the Visibility Queue. Powers `ListWorkflowExecutions`, `CountWorkflowExecutions`, custom Search Attributes, and AOUI/Web UI filtering.

**Temporal Semantic Guarantee:**
- Strong consistency on execution state transitions; eventual consistency on Visibility search queries.
- Rich filtering by status, type, start/close time, and typed custom Search Attributes.

**Our Port Guarantee:**
- `ExecutionHistoryPort` (write-ahead event log, strongly consistent) separated from read/search projections (`OpsInsightPort` and proposed `VisibilityPort`, eventually consistent).
- Custom typed search attributes (keyword, int, double, bool, datetime) indexed independently of the runtime engine so AOUI queries work identically across Temporal, Postgres, and MongoDB.

---

## 3. Temporal SDK Execution Model

### 3.1 Commands vs. Events and Deterministic Replay

**Mechanics:**
- Workflow code does **not** execute side effects directly. When a Worker polls a **Workflow Task**, the SDK runs workflow code until it yields on an awaitable (Activity, Timer, Child Workflow, Signal, Update).
- Workflow code emits **Commands** (e.g., `ScheduleActivityTask`, `StartTimer`, `CompleteWorkflowExecution`) sent back to History via `RespondWorkflowTaskCompleted`.
- History validates Commands and appends corresponding **Events** (`ActivityTaskScheduled`, `TimerStarted`, `WorkflowExecutionCompleted`) to the append-only History log.
- On worker crash or cache eviction, a new Worker replays the entire History Event sequence through the workflow code. The SDK matches each Command emitted during replay against the recorded Event; if the code is non-deterministic (e.g., `System.currentTimeMillis()`, `UUID.randomUUID()`, unseeded `Random`, raw HTTP calls), replay raises a `NonDeterminismException`.

**Temporal Semantic Guarantee:**
- Durable execution state survives arbitrary process crashes without manually checkpointing every local variable.
- Completed Activities and Timers are never re-executed during replay; their recorded results are fed back deterministically.

**Our Port Guarantee:**
- **Crucial Architectural Divergence (Intentional):** Our domain flows are authored in **CNCF Serverless Workflow DSL** (declarative state machine) rather than arbitrary imperative replayable code.
  - On the **Temporal adapter**, a deterministic DSL interpreter workflow executes the Serverless Workflow definition inside Temporal's replay sandbox.
  - On our **own Postgres / MongoDB runtime**, the engine advances an **event-sourced state machine** directly from `ExecutionHistoryPort` events without requiring JVM coroutine replay or deterministic user-code restrictions.
- **Invariant Required on Both:** Completed steps are never re-executed on crash/restart; step inputs/outputs and timer fire times come strictly from recorded events; side effects live exclusively in Activities / Jobs (`JobPort`).

### 3.2 Workers Polling, Activities, Heartbeats, and Local Activities

**Mechanics:**
- **Long-Poll Workers:** Workers pull Workflow Tasks and Activity Tasks over gRPC long-polls with configurable concurrency slots (`maxConcurrentActivityTaskExecutions`, `maxConcurrentWorkflowTaskExecutions`) and optional worker-level rate limiting.
- **Activities:** Arbitrary non-deterministic I/O (HTTP, DB, LLM calls, CLI tools). Executed **at-least-once** by default under a `RetryPolicy` (initial interval, backoff coefficient, max interval, max attempts, non-retryable error types) and four timeouts: `SCHEDULE_TO_START`, `START_TO_CLOSE`, `SCHEDULE_TO_CLOSE`, `HEARTBEAT`.
- **Heartbeats:** Long-running Activities call `heartbeat(details)` periodically. The SDK throttles heartbeat RPCs to the server. If `HEARTBEAT` timeout elapses, the server cancels/fails the attempt and schedules a retry, passing the **last persisted heartbeat details** as the checkpoint to the next attempt. Heartbeat responses also carry cancellation requests back to the running Activity.
- **Local Activities:** Short-lived, low-latency Activities executed in-process on the Workflow Worker without round-tripping through Matching. Their result is recorded as a `MarkerRecorded` event in History. Trade-off: limited to short durations (bounded by Workflow Task timeout) and no independent Task Queue routing or server-side heartbeat tracking.

**Temporal Semantic Guarantee:**
- At-least-once Activity execution (or at-most-once with `maxAttempts = 1`).
- Checkpoint-resumable long-running work via Heartbeats + cooperative cancellation delivery.
- Sub-millisecond/low-overhead execution for trivial short steps via Local Activities.

**Our Port Guarantee:**
- `JobPort`:
  - Full `RetryPolicy` + all four timeout kinds (`SCHEDULE_TO_START`, `START_TO_CLOSE`, `SCHEDULE_TO_CLOSE`, `HEARTBEAT`) verified by TCK `@C3` and `@C7`.
  - `heartbeat(jobId, epoch, checkpoint)` persists checkpoint durably, verifies `epoch` (`RULE-EPOCH-01`), and returns cancellation status (`@C6`).
  - `LOCAL_STEP` declared as an optional capability flag: if supported, runs in-process with result recorded as a single step-completed event; if not supported, degrades transparently to a normal queued job.

### 3.3 Worker Versioning

**Mechanics:**
- In-flight workflows can run for days or months while new code deploys. Temporal supports:
  - **Patching (`Workflow.getVersion`):** Records a marker event so old runs follow the old branch and new runs follow the new branch.
  - **Worker Deployment Versioning (Build IDs / Pinned vs. Auto-Upgrade):** Routes Workflow Tasks for pinned executions to workers running their original Build ID while new executions route to the current default Build ID.

**Temporal Semantic Guarantee:**
- Safe zero-downtime deployment of workflow logic changes without breaking in-flight executions.

**Our Port Guarantee:**
- **Versioned DSL Definitions:** Every flow execution is pinned to the immutable `(flowDefinitionId, definitionVersion)` recorded in its `FlowStarted` event.
- New executions start on the latest published version; in-flight executions finish on their pinned version. This naturally mirrors Temporal's Pinned Worker Deployment model and also enables zero-downtime engine cutover (ADR-0002).

---

## 4. Temporal Client Model

**Mechanics:**
- **Start / Execute:** Starts a workflow with `WorkflowId`, `WorkflowIdReusePolicy`, and `WorkflowIdConflictPolicy` (`FAIL`, `USE_EXISTING`, `TERMINATE_EXISTING`). Returns a `WorkflowHandle` (`workflowId`, `runId`) to await `getResult()`.
- **Signal:** Asynchronous fire-and-forget message appended to History (`WorkflowExecutionSignaled`). Does not return a value or validate synchronously.
- **SignalWithStart:** Atomically starts the workflow if not running and delivers the signal in a single transaction.
- **Query:** Synchronous read-only inspection of current workflow state. Served by a Worker (via sticky cache or replay) without mutating History.
- **Update:** Synchronous, validated, state-mutating request-response. Runs a validator on the Worker; if rejected, nothing is written to History and the caller gets an immediate error; if accepted, writes `WorkflowExecutionUpdateAccepted` / `Completed` events and returns the computed response. Supports `UpdateWithStart` and `UpdateId` deduplication.
- **Cancel vs. Terminate:** Cancel requests graceful cleanup (compensations/sagas run); Terminate forcefully closes the execution immediately.

**Temporal Semantic Guarantee:**
- Strongly typed handle-based interaction supporting async events (Signals), synchronous read-only views (Queries), and synchronous validated mutations (Updates).
- Atomic `SignalWithStart` and `UpdateWithStart` avoiding check-then-act races.

**Our Port Guarantee:**
- `FlowRuntimePort`:
  - `start(StartFlowCommand)` with `idempotencyKey`, `ConflictPolicy` (`FAIL`, `USE_EXISTING`, `TERMINATE_EXISTING`), returning `FlowHandle`.
  - `signal(flowId, signalName, payload, idempotencyKey)` and atomic `signalWithStart(...)`.
  - `query(flowId, queryName, args)` reading from materialized state / read projection without mutating history.
  - `update(flowId, updateName, payload, idempotencyKey)` with capability flag `SYNC_UPDATE`: synchronous validation + response when supported; defined fallback (signal + correlation-id poll / event await) when a backend lacks native synchronous update.
  - Distinct `cancel()` (triggers DSL compensation) and `terminate()` (immediate forced close).

---

## 5. Temporal Durable AI Model

**Mechanics (from `docs.temporal.io/ai`):**
- **Durable Agents:** An AI agent loop (reason → select tool → execute tool → observe → repeat) runs as a durable Workflow. If the worker crashes mid-conversation or after 12 tool calls, the agent resumes from step 13 with full message history intact.
- **LLM & Tool Calls as Activities:** Every LLM inference call (e.g., Spring AI `ChatClient`, Gemini, OpenAI) and external tool invocation is wrapped as an Activity with independent retry policies, rate limits, timeouts, and heartbeats for long-running tool scans.
- **MCP (Model Context Protocol) Gateways:** Agent tool calls route through an MCP gateway activity supporting policy checks, human approval gates, and resumable paginated scans (checkpointed via Activity heartbeats).
- **Human-in-the-Loop (HITL):** The agent workflow suspends durably (zero compute held) waiting on a Signal or Update for human approval, feedback, or tool-call authorization, with an escalation timer if no response arrives.
- **Multi-Turn / Long-Term Memory:** Conversation state is stored in workflow state / external memory store; long conversations use `Continue-As-New` to bound history size while carrying over summarized context.

**Temporal Semantic Guarantee:**
- Crash-proof multi-step agent execution where expensive LLM calls and non-idempotent tool calls are not duplicated on restart.
- Zero-resource durable suspension during human approval waits (hours or days).
- Clean separation between deterministic orchestration loop and non-deterministic model/tool I/O.

**Our Port Guarantee:**
- `AgentSessionPort` + `FlowRuntimePort` + `JobPort`:
  - Each agent session is a durable flow execution; every turn, LLM call, and MCP tool invocation is a `JobPort` execution carrying an idempotency key (`RULE-IDEM-01`) and least-privilege principal (`RULE-AUTHZ-RES-01`).
  - Human-in-the-loop approvals are first-class named resources (`approval:<id>`) suspended durably via Signals/Updates + escalation timers.
  - Spring AI `ChatClient` and MCP tool adapters live in adapter modules, never leaking vendor SDKs into the domain core.
  - History compaction (`Continue-As-New` / snapshot rollover) bounds session history length while preserving full auditability in `ExecutionHistoryPort`.

---

## 6. Consolidated Semantic Guarantee Matrix

| # | Temporal Component | Semantic Guarantee | Our Port & Rule | Hardest Part to Reproduce |
| :--- | :--- | :--- | :--- | :--- |
| 1 | Frontend | Auth, rate limit, idempotent routing | API layer + `RateLimitPort` + `RULE-AUTHZ-RES-01` + `RULE-IDEM-01` | Consistent payload-hash idempotency across all commands |
| 2 | History Shards | Single-writer linearizability per execution | `FlowRuntimePort` + `LeasePort` | Partitioned ownership without global lock bottlenecks |
| 3 | `RangeID` Fencing | Zombie owners rejected by storage | `LeasePort` + `RULE-EPOCH-01` | Enforcing `epoch` check on *every* state/event/task write |
| 4 | Atomic State Transition | State + Event + Queue Task committed together | `ExecutionHistoryPort` + Outbox | Avoiding dual-write races across DB and Kafka |
| 5 | Timer Queue | Durable, crash-safe timers & retry backoffs | `FlowRuntimePort` / `TimerStorePort` | High-fanout timer precision and clock-skew resilience |
| 6 | Matching Sync Match | Zero-DB-write dispatch when poller waits | `JobPort` + optional `FastDispatchPort` | Low-latency push without sacrificing durable fallback |
| 7 | Matching Partitions & Fairness | High-throughput dispatch without key starvation | `JobPort` (`FAIRNESS_DISPATCH`) | Weighted fair queueing across distributed workers |
| 8 | Sticky Queues | Worker cache affinity with safe fallback | Optional `STICKY_CACHE` capability | Cache invalidation on epoch change / version cutover |
| 9 | Deterministic Replay | Crash recovery without re-running completed steps | Event-sourced DSL state machine | Guaranteeing zero duplicate side effects on crash |
| 10 | Heartbeat Checkpoints | Resume long jobs from last checkpoint + cancel | `JobPort.heartbeat(id, epoch, cp)` | Coalescing high-frequency heartbeats without DB hotspots |
| 11 | Client Update | Synchronous validated state mutation | `FlowRuntimePort.update` (`SYNC_UPDATE`) | Low-latency sync round-trip over async queues |
| 12 | Visibility | Filter/count executions by custom attributes | `OpsInsightPort` / `VisibilityPort` | Keeping search index consistent without blocking writes |
| 13 | Durable AI / MCP | Crash-proof agent loops + HITL + tool auth | `AgentSessionPort` + `JobPort` + `RULE-AUTHZ-RES-01` | Bounded history rollover + idempotent external tool calls |
