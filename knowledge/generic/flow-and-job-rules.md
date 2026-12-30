---
pack: flow-and-job-rules
kind: generic
version: 0.1.0
stage: v_sketch
placement: Design copy in this repository. Per ADR-0001 the generic rules are owned by the CoE repository (standards owner); this copy is the source for that move.
---

# Knowledge Pack: Flow and Job Rules (generic)

Engine-neutral rules for anyone designing or changing jobs, flows and steps. Attached to orchestrator orders as context together with the pack of the active adapter.

## Jobs

1. A **Job** is one durable unit of work with a JobId, a queue, a handler, input, RetryPolicy and Timeouts.
2. Delivery is **at-least-once** by default. A job may run more than once.
3. Every handler **must be idempotent**. Use the idempotency key from the handler context for side effects.
4. `max_attempts = 1` opts into at-most-once.
5. Deduplication at submit time (JobId + ConflictPolicy) and idempotent handlers solve different problems; use both.
6. Duplicate JobId: `USE_EXISTING` returns the existing job; `FAIL` rejects.
7. Long jobs heartbeat and store a checkpoint. After a lost heartbeat the next attempt resumes from the last checkpoint.
8. Classify errors as retryable or non-retryable. Non-retryable errors stop retries immediately.
9. Use fairness keys for tenants or families that share workers, so one backlog cannot starve others.
10. Cancellation is cooperative; handlers check for cancellation at safe points.

## Flows and steps

1. A **Flow** is a versioned, engine-neutral definition of steps. Running executions stay on the version they started with.
2. The same handler runs as a job or as a step.
3. Signals are asynchronous; updates are validated and synchronous.
4. Durable timers survive restarts. AwaitApproval is a signal wait plus a timer.
5. Flow state is rebuilt from recorded events, never by re-executing handler code for its side effects.

## Engine neutrality

1. Domain code, handlers and AOUI never import an engine SDK.
2. Use engine-specific features only after checking the capability flag, and degrade gracefully.
3. Every adapter must pass the shared contract TCK.
