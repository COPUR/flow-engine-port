# ADR-0003: Temporal Compatibility Levels

**Status:** Proposed (build-time reverse-engineering recommendation)  
**Stage:** `v_sketch`  
**Requirement (`RULE-OPEN-01`):** Stay both Temporal-compatible and decoupled from Temporal, able to run as an open system on PostgreSQL, MongoDB, distributed Kafka, and Redis without Temporal ever becoming a hard dependency.  
**Sizing Standard:** COSMIC Function Points (**ISO 19761 / COSMIC**). CFP measures **functional size only** (Entry `E`, Exit `X`, Read `R`, Write `W` data movements; 1 CFP per movement, minimum 2 per functional process) and excludes non-functional/technical effort. Effort calibration (`Effort = β0 + β1 × CFP`) requires local historical pairs and is intentionally not fabricated here.

---

## 1. Compatibility Levels Considered

| Level | Name | Definition | Who Can Use It |
| :--- | :--- | :--- | :--- |
| **L1** | **Concept & Semantic Compatible** | Our CNCF Serverless Workflow DSL, Ports, CloudEvents, and TCK preserve Temporal's core durable-execution semantics (atomic transitions, idempotency, epoch fencing, heartbeats, timers, signals/updates, sagas, retries, fairness, schedules, durable AI) with zero vendor types. | All domain code, AOUI, and every open-system backend (Postgres, MongoDB, Kafka, Redis). |
| **L2** | **Temporal Runtime Adapter** | A dedicated Spring Boot starter (`flow-runtime-temporal`) implements `FlowRuntimePort`, `JobPort`, and `SchedulePort` on Temporal Server while keeping our own `ExecutionHistoryPort` as the system of record and projecting Temporal history into it. | Teams that want to run our DSL flows on Temporal Cloud or self-hosted Temporal today and swap to Postgres/MongoDB later with zero domain changes. |
| **L3** | **SDK-Facade / Client-API Compatible Layer** | Exposes a Temporal-shaped Java API facade (mimicking `WorkflowClient`, `WorkflowStub`, `ActivityStub`, `@WorkflowMethod`, `@ActivityMethod`) backed by our engine-neutral ports so code written in Temporal Java SDK style can compile against our engine with minimal import changes. | Existing Java services with imperative Temporal SDK code that do not want to adopt CNCF Serverless Workflow DSL. |
| **L4** | **Wire-Compatible with Temporal gRPC API** | Implements Temporal's protobuf `WorkflowService` gRPC wire protocol (including `PollWorkflowTaskQueue`, `RespondWorkflowTaskCompleted`, deterministic history event protobuf encoding, and sticky queues) on top of our Postgres/MongoDB/Kafka engine so unmodified upstream Temporal SDK workers (Go, TypeScript, Python, Java) connect to our server. | Polyglot teams running unmodified Temporal SDKs who want a drop-in Temporal Server replacement. |

---

## 2. COSMIC Function Point (ISO 19761) Breakdown by Level

> **Note:** `docs/COSMIC_CFP.md` already sizes the base `v_sketch` (core ports, Temporal adapter baseline, and Postgres runtime MVP) at **200 CFP** (49 functional processes). The tables below measure the **functional size of each compatibility level** using COSMIC / ISO 19761 data movements so the marginal functional scope of L1–L4 is transparent and auditable.

### Level 1 — Concept & Semantic Compatibility (Core Port & TCK Contract)
*Already largely represented in base `v_sketch` processes 1–41; incremental additions for full Temporal semantic parity (epoch fencing, visibility port, MongoDB storage port, Redis fast-dispatch hint, TCK scenarios):*

| # | Functional Process | Trigger | E | X | R | W | CFP |
| :-: | :--- | :--- | :-: | :-: | :-: | :-: | :-: |
| 1 | Enforce monotonic epoch on state/lease write | Port mutation | 1 | 1 | 1 | 1 | 4 |
| 2 | Execute atomic `signalWithStart` | Client RPC / Event | 1 | 1 | 1 | 2 | 5 |
| 3 | Execute `continueAsNew` snapshot rollover | History threshold | 1 | 1 | 2 | 2 | 6 |
| 4 | Update pending durable timer deadline | Reschedule signal | 1 | 1 | 1 | 1 | 4 |
| 5 | Query visibility index by typed search attributes | AOUI / Ops query | 1 | 1 | 2 | 0 | 4 |
| 6 | Register & evaluate capability-flag fallback | Adapter bootstrap | 1 | 1 | 1 | 0 | 3 |
| 7 | Persist/resume MCP tool scan checkpoint | Heartbeat call | 1 | 1 | 1 | 1 | 4 |
| | **L1 Incremental Total** | | **7** | **7** | **9** | **7** | **30 CFP** |

### Level 2 — Temporal Runtime Adapter (`flow-runtime-temporal`)
*Translates our CNCF Serverless Workflow DSL + Ports onto Temporal Server and projects Temporal history back into our `ExecutionHistoryPort`:*

| # | Functional Process | Trigger | E | X | R | W | CFP |
| :-: | :--- | :--- | :-: | :-: | :-: | :-: | :-: |
| 1 | Interpret Serverless Workflow DSL deterministically | Workflow Task | 1 | 1 | 2 | 1 | 5 |
| 2 | Map `FlowRuntimePort` start/signal/query/update/cancel | Application call | 1 | 1 | 1 | 2 | 5 |
| 3 | Map `JobPort` submit/heartbeat/timeout/retry/fairness | Job dispatch | 1 | 1 | 1 | 2 | 5 |
| 4 | Map `SchedulePort` CRUD, pause, backfill, overlap | Schedule call | 1 | 1 | 1 | 1 | 4 |
| 5 | Project Temporal History events into `ExecutionHistoryPort` | History event | 1 | 1 | 1 | 2 | 5 |
| 6 | Verify idempotency payload hash ahead of Temporal ID policy | Every command | 1 | 1 | 1 | 1 | 4 |
| 7 | Route versioned cutover between Temporal and own engine | Cutover start | 1 | 1 | 2 | 1 | 5 |
| | **L2 Total** | | **7** | **7** | **9** | **10** | **33 CFP** |

*(L1 + L2 combined incremental/adapter functional size = **63 CFP** on top of the engine-neutral core; most of L2 is already accounted for within the existing 200 CFP `v_sketch` baseline.)*

### Level 3 — SDK-Facade / Client-API Compatible Layer (Out of Scope)

| # | Functional Process | Trigger | E | X | R | W | CFP |
| :-: | :--- | :--- | :-: | :-: | :-: | :-: | :-: |
| 1 | Scan & bind `@WorkflowInterface` / `@ActivityInterface` proxies | Worker startup | 1 | 1 | 2 | 1 | 5 |
| 2 | Translate `WorkflowClient` / `WorkflowStub` typed calls | Client invocation | 1 | 1 | 1 | 1 | 4 |
| 3 | Bridge imperative coroutine/awaitables onto state machine | Workflow step | 2 | 2 | 2 | 2 | 8 |
| 4 | Implement deterministic replay sandbox (clock, UUID, Random) | Replay step | 2 | 1 | 2 | 2 | 7 |
| 5 | Translate `Workflow.getVersion` patching markers | Version branch | 1 | 1 | 2 | 1 | 5 |
| 6 | Emulate `CancellationScope`, `Async`, `Promise`, `Saga` | User code | 2 | 2 | 2 | 2 | 8 |
| 7 | Emulate `ActivityExecutionContext` & heartbeat throttling | Activity call | 1 | 1 | 1 | 2 | 5 |
| 8 | Translate Temporal exception hierarchy (`ApplicationFailure`) | Failure | 1 | 1 | 1 | 1 | 4 |
| | **L3 Incremental Total** | | **11** | **10** | **13** | **12** | **46 CFP** |

*(Note: CFP measures functional size only; L3's **non-functional/technical effort** is disproportionately high because building and maintaining a deterministic JVM replay sandbox is complex and fragile, and it directly undermines our declarative Serverless Workflow DSL.)*

### Level 4 — Wire-Compatible with Temporal gRPC API (Out of Scope)

| # | Functional Process | Trigger | E | X | R | W | CFP |
| :-: | :--- | :--- | :-: | :-: | :-: | :-: | :-: |
| 1 | Serve `WorkflowService` lifecycle RPCs (Start/Signal/Query/Update/Terminate/Reset) | gRPC request | 3 | 3 | 3 | 3 | 12 |
| 2 | Serve `PollWorkflowTaskQueue` & `RespondWorkflowTaskCompleted` | Worker poll | 3 | 3 | 3 | 4 | 13 |
| 3 | Serve `PollActivityTaskQueue` & `RespondActivityTaskCompleted/Failed/Heartbeat` | Worker poll | 3 | 3 | 2 | 3 | 11 |
| 4 | Encode/decode 50+ Temporal `HistoryEvent` protobuf types & command state machine | State transition | 3 | 3 | 4 | 4 | 14 |
| 5 | Implement sticky task queue protocol & partial history delta pagination | Worker replay | 2 | 2 | 3 | 2 | 9 |
| 6 | Implement `OperatorService` & `AdminService` (Namespaces, Search Attributes, Schedules, Build IDs) | Admin/Ops RPC | 3 | 3 | 3 | 3 | 12 |
| 7 | Maintain Temporal Visibility SQL query parser (`ListWorkflowExecutions`) | Visibility RPC | 2 | 2 | 3 | 1 | 8 |
| 8 | Track upstream Temporal protobuf & SDK protocol breaking changes | SDK upgrade | 2 | 2 | 2 | 2 | 8 |
| | **L4 Incremental Total** | | **21** | **21** | **23** | **22** | **87 CFP** |

*(Again, CFP captures only functional size: 87 CFP understates the massive non-functional engineering burden of re-implementing Temporal Server's exact protobuf event state machine and staying wire-compatible with every upstream SDK release.)*

---

## 3. Comparison & Exit Cost Matrix

| Level | Incremental Size (ISO 19761) | Technical Risk | Coupling to Temporal | Exit Cost (Leaving Temporal) | Reversal Plan |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **L1** | 30 CFP | Low | **None** | **Low** — concepts are industry-standard durable execution | N/A (baseline architecture) |
| **L2** | 33 CFP | Low–Medium | **Isolated** to `flow-runtime-temporal` starter | **Low–Medium** — remove starter module, switch Spring profile to Postgres/MongoDB, version-routed cutover + epoch bump | Delete `flow-runtime-temporal` module; domain & AOUI untouched |
| **L3** | +46 CFP | High (JVM replay determinism bugs) | **High** — Temporal SDK idioms leak into business code | **High** — must maintain a custom Temporal-clone SDK forever or rewrite callers to DSL | Deprecate facade annotations and migrate services to Serverless Workflow DSL |
| **L4** | +87 CFP | Very High (chasing upstream gRPC/SDK protocol) | **Severe** — Temporal's wire protocol becomes our hard dependency | **Very High** — locked into Temporal's protobuf history schema and SDK release cadence | Abandon wire server and migrate workers to our native ports |

---

## 4. Decision & Recommendation

**Adopt L1 + L2 now. Explicitly reject L3 and L4 as out of scope.**

### Justification with Evidence
1. **Honors `RULE-OPEN-01` without self-sabotage:** L1 + L2 lets us run every flow on Temporal today *and* on PostgreSQL, MongoDB, Kafka, and Redis tomorrow with zero domain code changes, verified continuously by the shared Gherkin TCK.
2. **L4 violates the spirit of decoupling:** Re-implementing Temporal's gRPC wire protocol (L4) makes Temporal's proprietary protobuf history model and SDK replay protocol a **permanent hard dependency** on our own server. We would spend engineering capacity chasing upstream Temporal Server changes instead of evolving our own open system.
3. **L3 fights our UI-driven DSL architecture:** Our flows are authored visually in AOUI and serialized as **CNCF Serverless Workflow DSL**. Adding an imperative Java SDK replay facade (L3) introduces a second programming model, requires a non-trivial deterministic replay sandbox, and gives no benefit for DSL-authored flows.
4. **Clear re-evaluation trigger:** L3 would only be reconsidered if we acquire a large legacy Java codebase with >20 existing imperative Temporal workflows that cannot be migrated to DSL; L4 would only be reconsidered if we ever intend to ship a commercial drop-in Temporal Server replacement for third-party polyglot Temporal SDK users. Neither applies today.
