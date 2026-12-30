@tck @temporal-compat @open-system
Feature: Temporal semantic compatibility and open-system portability TCK
  Every scenario verifies a semantic guarantee reverse-engineered from Temporal
  (docs/reverse-engineering/TEMPORAL-REVERSE-ENGINEERING.md) and declares the
  backends on which it must pass. Scenarios requiring an optional capability
  (@capability:*) report skipped-by-capability when undeclared, never silently passed.

  Background:
    Given the target runtime and infrastructure adapters are started through the TCK harness

  # 1. Frontend: Idempotency + Payload Hash (RULE-IDEM-01)
  @guarantee:frontend-idem @RULE-IDEM-01 @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Replaying a flow start with the same idempotency key and payload returns the original handle
    When a flow "order-flow" is started with idempotency key "idem-100" and payload '{"amount":50}'
    And a second start arrives with idempotency key "idem-100" and payload '{"amount":50}'
    Then both calls return the same flow execution handle
    And only one execution is created in ExecutionHistoryPort

  @guarantee:frontend-idem @RULE-IDEM-01 @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Reusing an idempotency key with a different payload is rejected before engine mutation
    Given a flow "order-flow" was started with idempotency key "idem-101" and payload '{"amount":50}'
    When a start arrives with idempotency key "idem-101" and payload '{"amount":99}'
    Then the command is rejected with "IdempotencyConflict"
    And the existing execution state is unchanged

  # 2. Frontend: RBAC-as-Resource (RULE-AUTHZ-RES-01)
  @guarantee:frontend-authz @RULE-AUTHZ-RES-01 @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Deny-by-default RBAC rejects unauthorized flow, job, tool, or approval access and audits the denial
    Given principal "agent-readonly" has no allow policy for action "approve" on resource "approval:apr-42"
    When principal "agent-readonly" attempts action "approve" on "approval:apr-42"
    Then the request is rejected with "AccessDenied" before any runtime port call
    And an audit record is written with principal "agent-readonly", resource "approval:apr-42", and decision "DENY"

  # 3. History: Atomic State Transition (State + Event + Outbox/Task)
  @guarantee:history-atomic @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A step completion commits state, execution event, and next task atomically
    Given a running flow "atomic-flow" is executing step "step-1"
    When a simulated crash occurs immediately after "step-1" finishes committing
    Then either all three of state update, "StepCompleted" event, and "step-2" enqueue are present or none of them are
    And restarting the runtime leaves no orphan task and no lost wakeup

  # 4. History: RangeID / Monotonic Epoch Fencing (RULE-EPOCH-01)
  @guarantee:rangeid-fencing @RULE-EPOCH-01 @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A zombie worker with a stale epoch cannot commit state, checkpoint, or completion
    Given worker "w-old" acquired a lease on job "job-fence-1" with epoch 1
    And the lease expired and worker "w-new" acquired job "job-fence-1" with epoch 2
    When worker "w-old" attempts to heartbeat or complete job "job-fence-1" using epoch 1
    Then storage rejects the write with "StaleEpochException"
    And worker "w-new" completes job "job-fence-1" cleanly with epoch 2

  # 5. History: Durable Timer Queue & Updatable Timer
  @guarantee:durable-timer @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A durable timer survives a full runtime restart and fires once its deadline passes
    Given a flow "timer-flow" is waiting on a durable timer of 3 seconds
    When the runtime process restarts after 1 second
    Then the timer fires after the remaining 2 seconds within configured tolerance
    And the flow resumes and completes

  @guarantee:updatable-timer @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Updating a pending timer cancels the old deadline and bumps the timer epoch
    Given a flow "resched-flow" has a pending timer "t-1" due in 10 seconds at epoch 1
    When a reschedule signal updates timer "t-1" to 2 seconds
    Then timer "t-1" advances to epoch 2 and fires in 2 seconds
    And the superseded epoch 1 deadline does not fire a second time

  # 6. Matching: Partitioned Pull Dispatch, Priority & Fairness
  @guarantee:matching-fairness @capability:FAIRNESS_DISPATCH @backend:temporal @backend:postgres @backend:mongodb @backend:kafka
  Scenario: Weighted fairness prevents a noisy tenant from starving a quiet tenant
    Given fairness key "tenant-burst" has 50 ready jobs on queue "shared-q"
    And fairness key "tenant-quiet" has 1 ready job on queue "shared-q"
    When workers dispatch from "shared-q"
    Then "tenant-quiet" starts within one weighted fairness round

  # 7. Matching: Sync Match / Fast-Path Dispatch Fallback
  @guarantee:sync-match-fallback @backend:postgres @backend:mongodb @backend:redis
  Scenario: Loss of the Redis fast-dispatch hint falls back cleanly to durable storage without losing jobs
    Given Redis fast-dispatch hints are enabled in front of durable job storage
    And Redis becomes unavailable immediately after job "job-fast-1" is committed
    When a worker polls durable storage
    Then job "job-fast-1" is claimed with a valid epoch and completed once

  # 8. Matching: Sticky Cache Eviction & Full Rebuild Fallback
  @guarantee:sticky-fallback @capability:STICKY_CACHE @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Evicting a worker's sticky cache rebuilds flow state without re-running completed steps
    Given flow "sticky-flow" completed steps "s1" and "s2" on worker "w1"
    When worker "w1" crashes and evicts its in-memory cache
    And worker "w2" picks up step "s3"
    Then worker "w2" rebuilds state from recorded history
    And steps "s1" and "s2" are not executed again

  # 9. SDK: Activity Heartbeat Checkpoint & Cooperative Cancellation
  @guarantee:heartbeat-checkpoint @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A long-running job resumes from its last heartbeat checkpoint after worker loss
    Given job "scan-1" recorded heartbeat checkpoint '{"cursor":"page-7"}' with epoch 1
    When the worker stops sending heartbeats and the heartbeat timeout expires
    Then the retry attempt acquires epoch 2 and receives checkpoint '{"cursor":"page-7"}'

  @guarantee:heartbeat-cancel @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A running job receives cooperative cancellation on its next heartbeat response
    Given job "long-1" is running and heartbeating every 1 second
    When the parent flow is cancelled
    Then the next heartbeat response for "long-1" indicates cancellation requested

  # 10. SDK: Local Activity / Local Step Capability & Degradation
  @guarantee:local-step @capability:LOCAL_STEP @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A local step runs in-process when supported and degrades to a queued job otherwise
    Given a flow with a short idempotent step marked "executionHint: local"
    When the flow executes
    Then the step result is durably recorded in ExecutionHistoryPort
    And the flow produces the same output whether LOCAL_STEP is enabled or degraded

  # 11. SDK: Worker / DSL Definition Versioning
  @guarantee:versioning @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Publishing v2 of a flow definition does not break in-flight v1 executions
    Given execution "exec-v1" is in-flight on flow definition "billing" version "1.0.0"
    When flow definition "billing" version "2.0.0" is published with a new step graph
    And execution "exec-v2" is started
    Then "exec-v1" finishes on version "1.0.0" without non-determinism errors
    And "exec-v2" runs on version "2.0.0"

  # 12. Client: SignalWithStart & Synchronous Validated Update
  @guarantee:signal-with-start @backend:temporal @backend:postgres @backend:mongodb
  Scenario: SignalWithStart atomically creates the flow and delivers the signal
    Given no flow execution exists for entity "cart-9"
    When SignalWithStart is invoked for "cart-9" with signal "addItem" and idempotency key "sws-1"
    Then flow "cart-9" is created and processes signal "addItem" exactly once

  @guarantee:sync-update @capability:SYNC_UPDATE @backend:temporal @backend:postgres @backend:mongodb
  Scenario: An invalid synchronous update is rejected without mutating ExecutionHistoryPort
    Given flow "account-1" has balance 100
    When synchronous update "withdraw" is invoked with amount 500
    Then the update is rejected synchronously with "InsufficientFunds"
    And no state-mutating event is appended to ExecutionHistoryPort

  # 13. Client: Saga Compensation & Continue-As-New
  @guarantee:saga @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A failing step triggers registered compensations in reverse order with idempotency keys
    Given flow "booking" completed "reserve-flight" and "reserve-hotel"
    When step "charge-card" fails with a non-retryable error
    Then compensations run in order "cancel-hotel", "cancel-flight"
    And each compensation carries a deterministic idempotency key

  @guarantee:continue-as-new @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Continue-As-New rolls over long-lived entity history while preserving state and auditability
    Given entity flow "session-1" reaches its history rollover threshold
    When Continue-As-New executes
    Then a new run starts with the carried state snapshot
    And the prior run closes as "CONTINUED_AS_NEW" while remaining readable in ExecutionHistoryPort

  # 14. Visibility: Typed Search Attributes
  @guarantee:visibility @backend:temporal @backend:postgres @backend:mongodb
  Scenario: Executions are queryable by status and custom typed search attributes
    Given flow "invoice-77" is started with search attributes '{"tenant":"acme","priority":1}'
    When OpsInsightPort queries executions where tenant equals "acme" and priority equals 1
    Then execution "invoice-77" is returned in the visibility result

  # 15. Durable AI & MCP + Human-in-the-Loop
  @guarantee:durable-ai-mcp @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A durable AI agent resumes after a worker crash without duplicating completed LLM or MCP tool calls
    Given an agent session completed turn 1 LLM call and MCP tool call "search-docs"
    When the worker crashes before turn 2 and a new worker resumes the session
    Then turn 1 LLM call and "search-docs" are not re-invoked
    And the session proceeds directly to turn 2

  @guarantee:hitl-approval @RULE-AUTHZ-RES-01 @backend:temporal @backend:postgres @backend:mongodb
  Scenario: A durable agent suspends for human approval and resumes when an authorized principal approves
    Given an agent session requires approval on resource "approval:deploy-9"
    When the session suspends waiting for approval
    And an authorized principal approves "approval:deploy-9" with idempotency key "apr-k1"
    Then the session resumes and executes the gated step once

  # 16. Enterprise Kafka & Distributed Redis Safety
  @guarantee:kafka-rebalance-dedup @RULE-IDEM-01 @RULE-EPOCH-01 @backend:kafka @backend:postgres @backend:mongodb
  Scenario: Kafka consumer rebalance and message replay cause no duplicate side effects and drop stale epochs
    Given EventBusPort runs on Kafka 4 KRaft with cooperative-sticky rebalance and manual commit
    When a consumer rebalances mid-batch and replays an already-processed CloudEvent and a stale-epoch event
    Then the replayed event is deduplicated via the durable idempotency store
    And the stale-epoch event is discarded without mutating state

  @guarantee:redis-failover-safety @backend:redis @backend:postgres @backend:mongodb
  Scenario: Redis cluster failover degrades cache and rate limit per policy without corrupting state or leases
    Given CachePort and RateLimitPort use Redis Cluster while leases and history live in durable storage
    When Redis experiences a primary failover
    Then active leases and epochs remain intact in durable storage
    And cache misses fall through cleanly to durable storage
