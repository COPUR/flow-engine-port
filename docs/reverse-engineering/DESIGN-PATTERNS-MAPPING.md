# Temporal Design Patterns Mapping

**Stage:** `v_sketch` (build-time study)  
**Source:** Every pattern cataloged in `docs.temporal.io/design-patterns` (10 categories, 33 patterns) plus Schedules and Durable AI / MCP patterns, mapped to **CNCF Serverless Workflow DSL**, our engine-neutral **Ports & Capability Flags**, and each **Backend Combination** (Temporal, PostgreSQL, MongoDB, Kafka 4.x KRaft, Redis).

---

## Pattern Mapping Architecture

```mermaid
flowchart LR
    DSL["CNCF Serverless Workflow DSL<br/>(do, fork, listen, wait, try/catch, call, emit, schedule)"]
    Ports["Engine-Neutral Ports<br/>(FlowRuntimePort, JobPort, SchedulePort,<br/>EventBusPort, LeasePort, RateLimitPort)"]
    Cap["Capability Flags<br/>(SYNC_UPDATE, LOCAL_STEP, FAIRNESS_DISPATCH,<br/>STICKY_CACHE, EAGER_START)"]

    DSL --> Ports
    Ports --> Cap
    Cap --> T["Temporal Adapter"]
    Cap --> P["PostgreSQL (+ Outbox / Kafka / Redis)"]
    Cap --> M["MongoDB Replica Set (+ Change Streams / Kafka / Redis)"]
```

---

## 1. Task Orchestration Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Child Workflows** | `call: flow` (nested flow invocation) with `parentClosePolicy` | `FlowRuntimePort.start` (with `parentFlowId`, `idempotencyKey`) | Native `ChildWorkflow` with `ParentClosePolicy` | Child row in `flow_executions` with `parent_flow_id`; child completion emits `ChildCompleted` event into parent tx | Child doc in `executions` with `parentFlowId`; replica-set txn appends completion to parent | Outbox → Kafka `ChildFlowCompleted` event keyed by `parentFlowId` |
| **Parallel Execution** | `fork` task with `compete: false` (fan-out / fan-in) | `FlowRuntimePort` + `JobPort` | `Async.function` / `Promise.allOf` | Fan-out inserts N `jobs` in one SQL tx; barrier counter in `flow_executions` decremented atomically on each completion | Fan-out inserts N `jobs` in replica-set tx; `$inc` barrier counter on `executions` doc | Kafka partitions distribute the N jobs across workers in parallel |
| **Pick First (Race)** | `fork` task with `compete: true` | `FlowRuntimePort` + `JobPort.cancel` | `Promise.anyOf` + `CancellationScope` | First branch to commit wins via CAS (`WHERE branch_winner IS NULL`); losing branches receive `cancel_requested = true` | First branch wins via `findOneAndUpdate({ _id, winner: null })`; losers marked cancelled | Redis optional fast-cancel hint; DB remains authoritative winner |

---

## 2. Workflow Messaging Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Signal with Start** | `listen` (trigger event) + `onStart` handler | `FlowRuntimePort.signalWithStart` (`RULE-IDEM-01`) | Native `SignalWithStart` RPC | Single SQL tx: `INSERT ... ON CONFLICT DO NOTHING` on `flow_executions` + append `SignalReceived` event | Single replica-set tx: `upsert` `executions` + append `SignalReceived` event | Inbound Kafka command topic keyed by `flowId` triggers `signalWithStart` |
| **Request-Response via Updates** | `listen` with `response` schema & validation expression | `FlowRuntimePort.update` (`SYNC_UPDATE` capability) | Native synchronous `UpdateWorkflow` with validator | Synchronous API validates against `flow_executions` under optimistic `epoch` check, commits event + state, returns result | Synchronous API validates in replica-set tx with `epoch` check, returns result | Fallback if async: signal + correlation-id await on `EventBusPort` |
| **Event Accumulator** | `for` / `while` loop + `listen` appending to state array until threshold or `wait` timer | `FlowRuntimePort` + `ExecutionHistoryPort` | Signal handler appending to list + `Workflow.await` | `SignalReceived` events appended; materialized `flow_executions.state_json` holds accumulator + flush timer in `timers` | Same in `executions.state` + `timers` collection | Kafka topic buffers bursty events; consumer batches into flow signals |

---

## 3. Entity & Lifecycle Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Entity Workflow (Actor)** | Long-lived flow keyed by entity ID (`ConflictPolicy.USE_EXISTING`) + `listen` loop | `FlowRuntimePort` + `LeasePort` (`RULE-EPOCH-01`) | Single-writer Workflow per entity ID | Single row per entity ID in `flow_executions` serialized by optimistic `epoch` / row lock | Single doc per entity ID in `executions` serialized by `epoch` | Kafka topic keyed by `entityId` gives natural single-partition ordering |
| **Continue-As-New** | Explicit `rollover` / `snapshot` lifecycle directive when event count > threshold | `FlowRuntimePort.continueAsNew` + `ExecutionHistoryPort` | Native `Workflow.continueAsNew` (new `runId`, clean history) | Creates new `run_id` carrying serialized state snapshot; old run closed as `CONTINUED_AS_NEW`; full history stays queryable in `ExecutionHistoryPort` | Same: new run doc with carried snapshot; TTL/archive policy on old closed run events | Compacted Kafka topic keeps latest snapshot keyed by `flowId` |
| **Updatable Timer** | `listen` (reschedule signal) racing `wait` (`compete: true`) in a loop | `FlowRuntimePort` + `TimerStorePort` | Cancel old timer via `CancellationScope`, start new timer | `UPDATE timers SET due_at = ?, epoch = epoch + 1 WHERE timer_id = ? AND status = 'PENDING'` | `findOneAndUpdate({ _id, status: 'PENDING' }, { $set: { dueAt }, $inc: { epoch: 1 } })` | None (timers never live in Kafka or Redis) |

---

## 4. External Interaction Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Polling External Services** | `call` with `RetryPolicy` (frequent) or loop + `wait` (infrequent) | `JobPort` (retry backoff) or `FlowRuntimePort` (timer loop) | Activity retry loop or `Workflow.sleep` + Activity | Short polls: `jobs` retry `next_attempt_at`; long polls: `timers` table + new job | Short polls: `jobs.nextAttemptAt`; long polls: `timers` collection + new job | Rate-limit external API polls via Redis `RateLimitPort` |
| **Long-Running Activity** | `call` with `HEARTBEAT` timeout & checkpoint state | `JobPort.heartbeat(jobId, epoch, checkpoint)` | Activity `heartbeat(details)` + `HeartbeatTimeout` | `UPDATE jobs SET heartbeat_at=now(), checkpoint=? WHERE id=? AND epoch=?` | `findOneAndUpdate({ _id, epoch }, { $set: { heartbeatAt, checkpoint } })` | Optional Redis debounce before DB flush (must flush < timeout) |
| **Delayed Start** | Flow `startDelay` or `wait` as first step | `FlowRuntimePort.start(startDelay)` | Native `WorkflowStartDelay` | Insert `flow_executions` in `SCHEDULED` + row in `timers` with `due_at = now + delay` | Insert `executions` in `SCHEDULED` + doc in `timers` with `dueAt` | None (Kafka lacks native arbitrary delay) |
| **Delayed Callback (Webhooks)** | `call` (register webhook with correlation/task token) + `listen` (callback event) + timeout | `FlowRuntimePort.signal` or `JobPort.completeByToken` (`RULE-IDEM-01`) | Async Activity Completion (`ActivityCompletionClient`) or Signal | Webhook endpoint looks up correlation token + `idempotencyKey`, completes waiting job/signal atomically | Same via unique index on `callbackToken` | Webhook ingress can publish to Kafka `callbacks` topic for burst absorption |
| **Approval (Human-in-the-Loop)** | `listen` for `approval:<id>` signal/update racing escalation `wait` timer | `FlowRuntimePort` + `RULE-AUTHZ-RES-01` (`approval:<id>`) | Signal/Update + `Workflow.await(timeout)` | Durable wait in `flow_executions` (zero worker threads held) + escalation row in `timers` | Same in `executions` + `timers` | AOUI receives `ApprovalRequested` CloudEvent via `EventBusPort` / Kafka |

---

## 5. Distributed Transaction Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Saga Pattern** | `try / catch` with ordered compensation stack (LIFO `call` steps) | `FlowRuntimePort` + `JobPort` (`RULE-IDEM-01` on every compensation) | Temporal `Saga` helper executing compensations in reverse order | Completed step IDs recorded in `execution_events`; on failure, state machine executes registered compensation jobs in LIFO order with idempotency keys | Same: compensation stack persisted in `executions.state` + `execution_events` | Compensation events published to `EventBusPort` / Kafka for audit |
| **Early Return** | `UpdateWithStart` or `emit` early response once Phase 1 completes while Phase 2 continues async | `FlowRuntimePort.updateWithStart` (`SYNC_UPDATE`) or `start` + await Phase-1 event | `UpdateWithStart` returns after Phase 1; workflow continues Phase 2 | API starts flow, awaits Phase-1 completion notification (`LISTEN/NOTIFY`), returns HTTP response while Phase-2 jobs run async | Same using MongoDB Change Streams to await Phase-1 state transition | Redis Streams / Kafka notification for fast Phase-1 wakeup |

---

## 6. Error Handling & Retry Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Fixed Count of Retries** | `catch.retry.limit.attempt.count` | `JobPort` `RetryPolicy(maxAttempts)` | Native `RetryOptions.maximumAttempts` | `attempt < max_attempts` check on failure; reschedule with `next_attempt_at` | Same in `jobs` doc | Failed-after-max jobs emit DLQ CloudEvent to Kafka DLQ topic |
| **Fixed Wall-Time Retries** | `catch.retry.limit.duration` | `JobPort` `SCHEDULE_TO_CLOSE` timeout | Native `ScheduleToCloseTimeout` | `deadline_at` column enforced by timer sweeper & claim query | `deadlineAt` field enforced by timer sweeper & claim query | None |
| **Non-Retryable Errors** | `catch.errors.with.type` (`nonRetryableErrorTypes`) | `JobPort` `RetryPolicy.nonRetryableTypes` | Native `doNotRetry` list | Error classifier checks `non_retryable_types`; transitions directly to `FAILED` | Same | Routes immediately to Kafka DLQ without retry churn |
| **Delayed Retry** | `catch.retry.delay` (custom per-error delay) | `JobPort.fail(error, nextRetryDelay)` | `ApplicationFailure.newFailureWithDelay` | Sets `next_attempt_at = now() + override_delay` in `jobs` | Sets `nextAttemptAt = now + overrideDelay` | None |
| **Fast/Slow Retries** | Two-tier `try/catch`: inner fast retry policy, outer `wait` + slow retry loop | `JobPort` + `FlowRuntimePort` timers | Activity fast retries + Workflow sleep slow retries | Inner: `jobs` backoff; outer: `timers` table sleep + re-enqueue | Inner: `jobs` backoff; outer: `timers` collection sleep | None |
| **Retry Alerting via Metrics** | Emitted `JobAttemptFailed` CloudEvent + Micrometer counters | `OpsInsightPort` + `EventBusPort` | SDK metrics + interceptor | Counter incremented + `JobAttemptFailed` outbox event on every retry | Same | Kafka streams retry events to Ops Insight / alerting |
| **Resumable Activity** | `call` with checkpoint read/write via heartbeat | `JobPort.heartbeat` (`@C6`) | `Activity.getExecutionContext().getHeartbeatDetails()` | Next attempt reads persisted `jobs.checkpoint` column | Next attempt reads persisted `jobs.checkpoint` field | None (checkpoint must be durable in DB) |

---

## 7. Batch Processing Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Fan-Out with Child Workflows** | `for` over batch items invoking `call: flow` | `FlowRuntimePort` | Child workflows per item/chunk | Inserts N child `flow_executions` in chunked transactions | Inserts N child `executions` docs in chunked replica-set txns | Kafka distributes child start events across partitions |
| **Batch Iterator** | `for` loop over page cursor + `continueAsNew` every K pages | `FlowRuntimePort` + `JobPort` | Loop + `ContinueAsNew(nextCursor)` | Persists `cursor` in `flow_executions.state_json`; rolls over run every K pages | Same in `executions.state` | None |
| **Sliding Window** | `fork` with bounded concurrency semaphore (max M in-flight) | `FlowRuntimePort` + `JobPort` | Bounded in-flight `Promise` set + `Promise.anyOf` refill | Dispatcher tracks `in_flight_count < window_size`; each completion triggers next item | Same with atomic `$inc` on `inFlightCount` | Kafka consumer `max.poll.records` + worker concurrency semaphore |
| **MapReduce Tree** | Recursive `call: flow` splitting range `[lo, hi]` into binary tree of child flows | `FlowRuntimePort` | Recursive Child Workflows aggregating leaf results | Recursive child `flow_executions` with parent barrier aggregation | Recursive child `executions` with parent barrier aggregation | Kafka spreads leaf jobs across worker fleet |

---

## 8. QoS & Throughput Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Downstream Rate Limiting** | Queue-level or handler-level `rateLimit` policy | `RateLimitPort` + `JobPort` | Task Queue `maxTasksPerSecond` | Token bucket checked before claim (or Redis `RateLimitPort`) | Same | **Redis primary:** atomic Lua GCRA/token-bucket with `{downstream}` hash tag |
| **Priority** | Step/job `priority` attribute (1 = highest) | `JobPort` (`@C5`) | Native Task Queue Priority | Index on `(queue, status, priority ASC, created_at ASC)` + `SKIP LOCKED` | Compound index `{ queue: 1, status: 1, priority: 1, createdAt: 1 }` | Separate priority topics or weighted consumer polling |
| **Fairness** | Step/job `fairnessKey` + `fairnessWeight` | `JobPort` (`FAIRNESS_DISPATCH`, `@C5`) | Native Task Queue Fairness keys/weights | Weighted round-robin cursor across active `fairness_key` buckets | Same using fairness cursor collection | Redis per-key rate limits prevent single tenant flooding Kafka partitions |

---

## 9. Performance & Latency Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Local Activities** | Step annotated `executionHint: local` (short, idempotent) | `JobPort` (`LOCAL_STEP` capability; fallback = normal job) | Native `LocalActivityStub` (`MarkerRecorded`) | Runs inline in flow worker thread; single `StepCompleted` event appended to `execution_events` | Same inline execution + single event append | Skips Kafka/Redis entirely |
| **Early Return + Local Activities** | Phase 1 steps marked `executionHint: local` + Early Return | `SYNC_UPDATE` + `LOCAL_STEP` | `UpdateWithStart` + `LocalActivity` | Runs Phase 1 inline before committing & returning HTTP response; Phase 2 enqueued to `jobs` | Same | Skips broker round-trip on hot path |
| **Eager Workflow Start** | `start(eager: true)` hint | `FlowRuntimePort` (`EAGER_START` capability; fallback = normal start) | Native Eager Workflow Start to co-located Worker | Co-located API/worker immediately claims the new execution's first step in the same process after DB commit | Same | Optional Redis Streams / in-process wakeup skips poll delay |

---

## 10. Worker Configuration Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Worker-Specific Task Queues** | Dynamic queue name `host:<workerId>` on dependent steps | `JobPort` (named queues, `@C2`) | Worker polls both shared queue and `host:<id>` queue | Worker `SKIP LOCKED` query filters `queue IN ('shared', 'host:<id>')` | Worker `findOneAndUpdate` filters `queue: { $in: [...] }` | Dedicated partition or host-scoped Kafka topic / Redis Stream |
| **Activity Dependency Injection** | Handler registered as Spring Bean (`@Component`) | Spring Boot DI inside handler adapter | Spring DI injected into Activity impl beans | Identical Spring Bean handler registry | Identical Spring Bean handler registry | None |

---

## 11. Schedules & Durable AI Patterns

| Pattern | Serverless Workflow DSL Construct | Our Port(s) & Capability | Temporal Adapter | PostgreSQL Backend | MongoDB Backend | Kafka / Redis Role |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Schedules (Cron/Interval + Overlap)** | Flow `schedule` section (cron, tz, jitter, `overlapPolicy`) | `SchedulePort` | Native Temporal Schedules | `schedules` table with `next_fire_at`, overlap check (`SKIP`, `BUFFER_ONE`, `CANCEL_OTHER`, `ALLOW_ALL`) in SQL tx | `schedules` collection with `nextFireAt`, overlap check in replica-set tx | Emits `ScheduleTriggered` CloudEvent to Kafka |
| **Durable AI Agent Loop** | `while` loop: `call: llm` → `switch` tool calls → `call: tool` → observe | `AgentSessionPort` + `FlowRuntimePort` + `JobPort` | Durable Workflow + Spring AI Activity + Tool Activities | Event-sourced turn history in `execution_events`; LLM & tool calls run as idempotent `jobs` with retry & quota governor | Same in MongoDB `executions` + `events` + `jobs` | Redis `RateLimitPort` enforces LLM RPM/TPM caps; Kafka streams Ops Insight telemetry |
| **MCP Tool Gateway + Resumable Scan** | `call: mcp_tool` with `RULE-AUTHZ-RES-01` check + HITL approval + heartbeat cursor | `JobPort` + `AgentSessionPort` + `RULE-AUTHZ-RES-01` | MCP Gateway Activity with heartbeat cursor + Signal approval | Policy checked before job dispatch; paginated scan persists cursor in `jobs.checkpoint`; HITL suspends durably | Same | Redis caches read-only MCP tool schemas (TTL-bounded) |
