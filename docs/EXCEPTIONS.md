# Exception List

**Stage:** `v_sketch`

Every failure maps to a stable code, a neutral error type returned through the ports, and a deterministic handling rule. Adapters translate engine-specific errors into these codes; callers never see engine error types.

| Code | Condition | Neutral error | Handling |
| :--- | :--- | :--- | :--- |
| EX-001 | Definition fails schema validation | `InvalidDefinition` | Reject at save/validate; return all violations with paths; nothing persisted as published |
| EX-002 | Definition references an unregistered handler | `UnknownHandler` | Reject at publication; list missing handlers |
| EX-003 | Start references an unpublished or unknown definition version | `DefinitionNotFound` | Reject; no execution created |
| EX-004 | Duplicate JobId while a job with that id is open, ConflictPolicy `FAIL` | `JobAlreadyExists` | Reject; return existing job id in error details |
| EX-005 | Duplicate JobId while open, ConflictPolicy `USE_EXISTING` | none | Return handle to the existing job; no second job created |
| EX-006 | JobId reused after close against ReusePolicy | `JobAlreadyExists` | Reject within retention window |
| EX-007 | Handler throws a retryable error | none (attempt failure) | Schedule retry per RetryPolicy (`next_run_at`); emit `JobRetried` |
| EX-008 | Handler throws a non-retryable error type | `JobFailed` | Close as `FAILED`; no retry; emit `JobFailed` |
| EX-009 | Retries exhausted (`max_attempts`) | `JobFailed` | Close as `FAILED` with last error; step failure routed to flow error handling |
| EX-010 | Schedule-To-Start timeout | `JobTimedOut(SCHEDULE_TO_START)` | Close as `TIMED_OUT`; emit event; Ops Insight reports `NO_WORKER` |
| EX-011 | Start-To-Close timeout | `JobTimedOut(START_TO_CLOSE)` | Treat attempt as failed; retry if policy allows |
| EX-012 | Schedule-To-Close timeout | `JobTimedOut(SCHEDULE_TO_CLOSE)` | Close as `TIMED_OUT`; no further retries |
| EX-013 | Heartbeat timeout or lease expiry | `JobLeaseExpired` | Re-queue; next attempt receives last checkpoint; emit `JobLeaseExpired` |
| EX-014 | Handler not idempotent causes duplicate side effects | n/a (defect) | Prevented by contract: handlers must be idempotent; TCK duplicate-delivery scenario; finding recorded as debt |
| EX-015 | Signal to a closed or unknown flow | `FlowNotRunning` / `FlowNotFound` | Reject; no event appended |
| EX-016 | Update fails validation | `UpdateRejected` | Reject synchronously; state unchanged |
| EX-017 | Update targets closed flow | `FlowNotRunning` | Reject synchronously |
| EX-018 | Approval not received before deadline | none | AwaitApproval resolves `EXPIRED`; flow follows the timeout branch |
| EX-019 | Cancel requested | none | Cooperative cancellation delivered at next heartbeat or step boundary; state `CANCELLED` when acknowledged |
| EX-020 | Requested capability not supported by active adapter | `CapabilityNotSupported` | Reject with the capability name; caller degrades gracefully |
| EX-021 | Engine unavailable (Temporal server or Postgres down) | `EngineUnavailable` | Command rejected with retryable flag; no partial state; see RECOVERY.md |
| EX-022 | Outbox publish failure | none | Retry with backoff; events stay in outbox; consumers idempotent by event id |
| EX-023 | SSE client disconnects | none | Client reconnects with `Last-Event-ID`; stream resumes after that sequence |
| EX-024 | Tool call forbidden by ToolPolicy | `ToolForbidden` | Tool call not executed; AgentEvent records reason; turn continues with the refusal |
| EX-025 | Tool approval rejected or expired | `ToolApprovalDenied` | Tool call not executed; AgentEvent records decision |
| EX-026 | Model call fails | per RetryPolicy | Retry per RetryPolicy through model routing; after exhaustion the turn fails and is resumable |
| EX-027 | Worker crash mid-turn | none | Turn resumes from last completed marker; completed model or tool calls are not repeated |
| EX-028 | Ops Insight call for a scope outside the allow-list | `ScopeNotAllowed` | Reject; audit record with outcome `denied` |
| EX-029 | Ops Insight write or mutating operation requested | `ReadOnlyViolation` | Reject; audit record with outcome `denied` |
| EX-030 | Ops Insight backend unreadable | `InsightUnavailable` | Return partial result marked stale; audit record with outcome `error`; never report "healthy" on missing data |
| EX-031 | Knowledge pack version not found | `KnowledgePackNotFound` | Order proceeds with the latest approved pack of that name and records the substitution |
| EX-032 | Adapter swap while executions are running | `MigrationInProgress` | New starts go to the new engine only after drain or pinning rules in RECOVERY.md; running executions finish on the engine that started them |
| EX-033 | `io.temporal` imported outside the Temporal adapter | build failure | ArchUnit rule fails CI |
| EX-034 | Adapter fails a TCK scenario | build failure | Adapter cannot be released |
| EX-035 | Same idempotency key with a different payload | `IdempotencyConflict` | Reject; original result unchanged |
| EX-036 | Command without an idempotency key | `IdempotencyKeyRequired` | Reject |
| EX-037 | No matching allow policy | `AccessDenied` | Deny; audit the denial |
| EX-038 | Write with a stale epoch | `StaleEpoch` | Reject; producer stops acting as owner |
| EX-039 | Event from a fenced-out producer epoch | none | Ignore for state; record for audit |
| EX-040 | Event payload fails schema validation | `SchemaViolation` | Reject publish; producer fixes payload |
| EX-041 | Backward-incompatible schema change | build failure | CI fails |
| EX-042 | Consumer processing fails after bounded retries | none | Move event to DLQ; continue partition |
| EX-043 | Kafka unavailable | `EventBusUnavailable` | Events stay in outbox; relay retries |
| EX-044 | Redis unavailable | per policy | Cache miss falls through to source; rate limit denies or allows per policy; no state corruption |
| EX-045 | Principal lacks ACL on topic or consumer group | `AccessDenied` | Deny; audit |
