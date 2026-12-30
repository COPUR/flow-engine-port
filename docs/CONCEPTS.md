# Concept Model: Reverse-Engineered, Engine-Neutral

**Stage:** `v_sketch`

This product copies **semantics, not APIs or code**. Each concept below is described by the behavior a user or operator relies on, given an engine-neutral name owned by this product, and mapped to two implementations: the Temporal adapter and the own Java engine on PostgreSQL. The own engine adds **no new dependency**: it uses PostgreSQL features only (tables, unique indexes, `LISTEN`/`NOTIFY`, `FOR UPDATE SKIP LOCKED`, `jsonb`).

Sources: [Standalone Activity](https://docs.temporal.io/standalone-activity), [Job queues](https://docs.temporal.io/evaluate/development-production-features/job-queue), [samples-java](https://github.com/temporalio/samples-java), Temporal Agent Kit (experimental, MIT), [temporal-mcp](https://github.com/temporalio/temporal-mcp) (pre-release, MIT), Temporal skills. Concept-only borrowings: no source code is copied.

## 1. Jobs, flows and runtime

| # | Temporal concept | Our neutral term (port) | Temporal adapter mapping | Own Java engine implementation on Postgres (no new dependency) |
| :--- | :--- | :--- | :--- | :--- |
| C1 | Standalone Activity (a job started by a client without a workflow) | **Job** (`JobPort`) | `ActivityClient.start()` / `execute()` with `StartActivityOptions` (id, task queue, timeouts, retry options) | Row in `jobs` (id, job_id, queue, handler, input `jsonb`, state, attempt, policy); a job worker claims and runs the registered handler |
| C2 | Task Queue | **JobQueue** (`JobPort`, queue name on submit) | Temporal Task Queue polled by workers | `queue` column on `jobs`; workers wait on `LISTEN`/`NOTIFY` (channel per queue, notified on insert) with a fallback poll interval, and claim with `SELECT ... FOR UPDATE SKIP LOCKED` |
| C3 | Retry Policy (initial interval, backoff coefficient, maximum interval, maximum attempts, non-retryable error types) | **RetryPolicy** (value object on job and step options) | `RetryOptions` on the activity or standalone activity | Policy stored as `jsonb` on the job; on failure the engine computes `next_run_at = now + min(initial × coefficient^(attempt−1), max_interval)`, sets state `RETRY_SCHEDULED`; a non-retryable error type or `attempt = max_attempts` closes the job as `FAILED`; `max_attempts = 1` means at-most-once |
| C4 | Activity ID with ID Conflict Policy (Fail, Use Existing) and ID Reuse Policy | **JobId + ConflictPolicy** (`USE_EXISTING`, `FAIL`) and **ReusePolicy** | Activity ID, `ActivityIdConflictPolicy`, `ActivityIdReusePolicy` | Unique index on `(namespace, job_id)` for open jobs (partial unique index) plus a retained-jobs index; insert conflict → return the existing job (`USE_EXISTING`) or reject with `JobAlreadyExists` (`FAIL`); reuse after close follows ReusePolicy within the retention window |
| C5 | Priority, Fairness Key, Fairness Weight | **PriorityKey, FairnessKey, FairnessWeight** | `Priority` on `StartActivityOptions` (priority key, fairness key, fairness weight) | `priority` (lower value = higher priority, strict ordering within a fairness key), `fairness_key`, `fairness_weight`; dispatcher does weighted round-robin across fairness keys that have ready jobs, so no key starves while others keep submitting |
| C6 | Heartbeat with heartbeat details | **Heartbeat(checkpoint)** (`JobContext.heartbeat`) | `Activity.getExecutionContext().heartbeat(details)`; details of the last heartbeat are delivered to the next attempt | `heartbeat_at` timestamp plus `checkpoint jsonb` on the job; each heartbeat refreshes the lease; on lease expiry the job is re-queued and the next attempt receives the last checkpoint and resumes from it |
| C7 | Schedule-To-Start, Start-To-Close, Schedule-To-Close, Heartbeat timeouts | **Timeouts** (value object `JobTimeouts`) | Same four timeouts on activity options | `schedule_to_start_at`, `start_to_close_deadline`, `schedule_to_close_deadline`, `heartbeat_deadline` columns; a timeout sweeper closes or retries expired jobs with `TIMED_OUT` and the timeout kind |
| C8 | Workflow and Activity (workflow code orchestrates activities) | **Flow + Step** (`FlowRuntimePort`); the same handler runs as a job or as a step | One dynamic interpreter workflow executes the DSL deterministically and calls activities by handler name (pattern of the samples-java DSL sample) | Event-sourced step state machine: `flow_executions` plus append-only `flow_events`; each step is dispatched as a job to the same handler; state is rebuilt from events. **Not code replay**: handler code is never re-executed to rebuild state |
| C9 | Signal; Update (validated, synchronous) | **Signal** (asynchronous message) and **Update** (validated, synchronous request/response) (`FlowRuntimePort.signal`, `FlowRuntimePort.update`) | Workflow signal; workflow update with validator, caller waits for the result | Signal appended as an event and delivered to the waiting step; Update runs the registered validator first, is rejected synchronously if invalid, otherwise applied in one transaction and returns the result to the caller |
| C10 | Durable timer (`Workflow.sleep`) | **DurableTimer** | Workflow timer | `timers` table with `due_at`; a timer dispatcher fires due timers and appends `TimerFired` |
| C11 | Wait for a signal with a timeout (human-in-the-loop) | **AwaitApproval** (HITL = signal wait plus timer) | `Workflow.await(timeout, condition)` completed by an approval signal | Approval row plus a timer with `due_at`; the first of approval signal or timer decides the outcome (`APPROVED`, `REJECTED`, `EXPIRED`) |
| C12 | Event History and visibility | **ExecutionHistory** events (`ExecutionHistoryPort`), CloudEvents | Mapped from workflow and standalone-activity history and describe/list APIs | `execution_events` table written in the same transaction as the state change (outbox); AOUI reads these events only |

## 2. Agent Session (from Temporal Agent Kit, experimental)

| # | Temporal concept | Our neutral term (port) | Temporal adapter mapping | Own Java engine implementation on Postgres (no new dependency) |
| :--- | :--- | :--- | :--- | :--- |
| C13 | Agent as a workflow; durable session | **AgentSession** (a Flow type) (`AgentSessionPort`) | One workflow per session | `agent_sessions` plus event-sourced `agent_session_events`; session state rebuilt from events |
| C14 | Durable turn (input, model call, tool calls, reply) | **Turn** (resumable) | Workflow message handler; model and tool calls as activities | `agent_turns` with turn state and step markers; after a crash the turn resumes from the last completed marker instead of repeating completed model or tool calls |
| C15 | Tool approval policies | **ToolPolicy** (`ALLOWED`, `APPROVAL`, `FORBIDDEN`) + **AwaitApproval** | Tool policy evaluated in the workflow; approval delivered by signal | Policy table per session/agent; `APPROVAL` creates an AwaitApproval (C11); `FORBIDDEN` fails the tool call with a recorded reason |
| C16 | Structured agent event stream | **AgentEvent** (CloudEvents: `message`, `tool_call`, `subagent`, `state`) | Workflow stream / streaming to the session UI | `agent_events` table plus SSE endpoint; AOUI renders sessions in agent language (turns, messages, tool calls, approvals, sub-agents) |
| C17 | Sub-agents | **SubAgent** (child session) | Child workflow | Child session row linked by `parent_session_id`; parent receives SubAgent AgentEvents |
| C18 | Retry of model and tool calls by policy | **RetryPolicy** (reused from C3) | Activity retry options for model and tool activities | Same RetryPolicy evaluation as jobs, applied to model-call and tool-call steps |

## 3. Ops Insight (from temporal-mcp, pre-release)

| # | Temporal concept | Our neutral term (port) | Temporal adapter mapping | Own Java engine implementation on Postgres (no new dependency) |
| :--- | :--- | :--- | :--- | :--- |
| C19 | "Why is this workflow stuck?" | **OpsInsightPort.stuckExecutions(reason)** | Event History inspection (pending activities, workflow task failures, timeouts) plus Visibility | Query `flow_executions`, `jobs` and `timers` for executions with no progress beyond thresholds; classify reason (`NO_WORKER`, `RETRY_BACKOFF`, `WAITING_APPROVAL`, `LEASE_EXPIRED`, `TIMER_OVERDUE`, `NO_PROGRESS`) |
| C20 | "Which runs failed in the last hour?" | **OpsInsightPort.failuresInWindow** | Visibility list query on closed status and close time | Query closed `FAILED`/`TIMED_OUT` executions and jobs in the window |
| C21 | "Is any worker polling the queue?" | **OpsInsightPort.queueHealth** (active pollers, backlog) | `DescribeTaskQueue` | Worker heartbeat table (`workers.last_poll_at`) for active pollers; count of ready jobs per queue for backlog; oldest ready-job age |
| C22 | Workflow history inspection | **OpsInsightPort.executionHistory(id)** | Event History | `execution_events` for the execution |
| C23 | Namespace allow-list and visible namespaces | **OpsInsightPort.readableScopes** | Configured targets and namespaces | Configured scope allow-list (namespaces/families) |
| C24 | Read-only by default; audit record per tool call | **Read-only mode + audit log** | temporal-mcp defaults | Database role with `SELECT` only for insight queries; every call writes one `ops_audit` record (caller, surface, operation, scope, outcome, latency) |

Exposed through three surfaces: an **MCP server**, the **AOUI API** and the Telegram **`/status`** command. All three call the same `OpsInsightPort`.

## 4. Knowledge Pack (from Temporal skills)

| # | Temporal concept | Our neutral term (port) | Temporal adapter mapping | Own Java engine implementation on Postgres (no new dependency) |
| :--- | :--- | :--- | :--- | :--- |
| C25 | Agent skills for developing, operating, serverless and cloud use | **KnowledgePack** (`KnowledgePort`): versioned, generic part plus adapter-specific part | `knowledge/temporal/`: determinism, replay, versioning, history limits | `knowledge/own-engine/`: event-sourced state machine constraints, lease and checkpoint rules, Postgres locking rules |
| C26 | Skill attached to a coding agent's context | **Order context attachment** | Packs selected by the active adapter | Packs stored as versioned files in the repo; the orchestrator attaches the generic pack plus the pack of the active adapter to orders as context |

## 5. Delivery semantics

- **At-least-once by default.** A job or step may run more than once (retry after failure, timeout, lost heartbeat, worker crash, lease expiry). Exactly-once execution is not promised by any adapter.
- **Idempotent handlers are required.** Every handler must make repeated attempts with the same JobId (or flow id + step id + attempt lineage) produce the same effect, for example by using the idempotency key passed in `JobContext`.
- **At-most-once** is opt-in per job with `max_attempts = 1`.
- **Deduplication at submit time** (JobId + ConflictPolicy) and **idempotent handlers** solve different problems; both are required.

## 6. Contract coverage

Every row C1–C26 has at least one scenario in the shared contract TCK ([features/tck_contract.feature](../features/tck_contract.feature)) that the Temporal adapter, the in-memory adapter and, later, the own Java engine adapter must pass. Agent Session, Ops Insight and Knowledge Pack rows are also covered by their context features.
