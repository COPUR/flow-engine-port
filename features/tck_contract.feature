@tck @contract
Feature: Shared contract TCK for every engine adapter
  Every adapter (Temporal, in-memory, and later the own Java engine on Postgres) must pass this suite.
  Each concept row C1-C26 in docs/CONCEPTS.md and each cross-cutting principle has at least one scenario.
  Scenarios that need a capability an adapter does not declare are reported as skipped by capability, never silently passed.

  Background:
    Given the adapter under test is started through its TCK harness

  # C1 Job
  @C1
  Scenario: A submitted job is durable before acknowledgement and runs once to completion
    When a job "job-c1" is submitted with handler "echo"
    Then the submission is acknowledged only after the job is persisted
    And the job completes with the handler result

  # C2 JobQueue
  @C2
  Scenario: Jobs are dispatched from their queue and a slow job does not block others
    Given queue "q1" has a slow job "slow-1" running
    When job "fast-1" is submitted on queue "q1"
    Then "fast-1" starts before "slow-1" finishes

  @C2
  Scenario: A job on one queue is not run by workers of another queue
    Given workers poll only queue "q2"
    When a job is submitted on queue "q1"
    Then the job stays ready until a worker polls "q1"

  # C3 RetryPolicy
  @C3
  Scenario: Retries follow the retry policy
    Given a job with RetryPolicy initial interval 1 second, backoff coefficient 2, max interval 5 seconds and max attempts 5
    When the handler fails with a retryable error 3 times and then succeeds
    Then the job completes on attempt 4
    And the retry delays are 1, 2 and 4 seconds within tolerance

  @C3
  Scenario: Max attempts 1 means at-most-once
    Given a job with max attempts 1
    When the handler fails
    Then the job closes as "FAILED"
    And the handler ran exactly once

  # C4 JobId + ConflictPolicy
  @C4
  Scenario: A duplicate JobId with USE_EXISTING returns the existing job
    Given job "dup-1" is running
    When job "dup-1" is submitted again with ConflictPolicy "USE_EXISTING"
    Then the handle of the running job "dup-1" is returned
    And only one job "dup-1" exists

  @C4
  Scenario: A duplicate JobId with FAIL is rejected
    Given job "dup-2" is running
    When job "dup-2" is submitted again with ConflictPolicy "FAIL"
    Then the submission is rejected with "JobAlreadyExists"

  # C5 Priority and fairness
  @C5
  Scenario: Higher priority jobs are dispatched first within a fairness key
    Given one worker with concurrency 1 is busy
    And jobs with priority 5 and priority 1 for fairness key "k1" are ready
    When the worker becomes free
    Then the priority 1 job starts first

  @C5
  Scenario: Fairness never starves a key
    Given fairness key "busy" keeps submitting jobs and holds 80 percent of the backlog
    And fairness key "quiet" has 1 ready job
    When workers dispatch jobs
    Then the "quiet" job starts within one weighted round
    And no ready fairness key waits longer than one weighted round

  # C6 Heartbeat checkpoint
  @C6
  Scenario: A lost heartbeat resumes from the last checkpoint
    Given job "hb-1" recorded checkpoint "offset-300"
    When heartbeats stop and the lease expires
    Then the next attempt receives checkpoint "offset-300"
    And the handler resumes from "offset-300"

  # C7 Timeouts
  @C7
  Scenario Outline: Each timeout is enforced
    Given a job with <timeout> of 2 seconds
    When <condition>
    Then the job is closed or retried as "TIMED_OUT" with timeout kind "<timeout>"

    Examples:
      | timeout           | condition                                   |
      | SCHEDULE_TO_START | no worker starts the job within 2 seconds   |
      | START_TO_CLOSE    | the attempt runs longer than 2 seconds      |
      | SCHEDULE_TO_CLOSE | the job is not finished within 2 seconds    |
      | HEARTBEAT         | no heartbeat arrives within 2 seconds       |

  # C8 Flow + Step
  @C8
  Scenario: A flow executes its steps in definition order
    Given a published flow with steps "a", "b", "c"
    When the flow starts
    Then steps run in order "a", "b", "c"
    And the flow completes

  @C8
  Scenario: Flow state is rebuilt from recorded events without re-running completed steps
    Given a flow completed steps "a" and "b"
    When the runtime restarts
    Then the flow state is rebuilt from its events
    And steps "a" and "b" are not executed again

  # C9 Signal and Update
  @C9
  Scenario: A signal resumes a waiting step
    Given a flow waits for signal "go"
    When signal "go" is sent
    Then the waiting step resumes

  @C9
  Scenario: An invalid update is rejected synchronously
    Given a flow accepts update "set-limit" with validation
    When update "set-limit" is sent with an invalid value
    Then the caller receives "UpdateRejected" synchronously
    And the flow state is unchanged

  @C9
  Scenario: A valid update returns its result synchronously
    When update "set-limit" is sent with a valid value
    Then the caller receives the update result synchronously

  # C10 DurableTimer
  @C10
  Scenario: A durable timer fires after a restart
    Given a flow waits on a durable timer of 10 seconds
    When the runtime restarts before the timer is due
    And the timer becomes due
    Then the timer fires once
    And the flow continues

  # C11 AwaitApproval
  @C11
  Scenario Outline: Approval outcome is the first of decision or deadline
    Given a flow waits for approval with a deadline of 5 seconds
    When <event>
    Then the approval resolves "<outcome>"

    Examples:
      | event                                  | outcome  |
      | the approver approves before deadline  | APPROVED |
      | the approver rejects before deadline   | REJECTED |
      | the deadline passes without a decision | EXPIRED  |

  # C12 ExecutionHistory
  @C12
  Scenario: Execution history is exposed as neutral CloudEvents in order
    Given a flow ran to completion
    When its execution history is read
    Then events are CloudEvents with neutral types
    And events are ordered by sequence
    And no event contains engine-specific type names

  # Delivery semantics
  @delivery
  Scenario: At-least-once delivery can repeat an attempt
    Given a job handler completed its side effect but the completion was not recorded
    When the job is retried
    Then the handler may run again
    And the side effect happens once because the handler is idempotent

  # C13-C18 Agent Session
  @C13
  Scenario: An agent session survives a runtime restart
    Given an agent session has 2 completed turns
    When the runtime restarts
    Then the session still has 2 completed turns

  @C14
  Scenario: A turn resumes from its last completed marker
    Given a turn completed its model call
    When the worker crashes during the tool call
    Then the turn resumes at the tool call
    And the model call is not repeated

  @C15
  Scenario: Tool policy APPROVAL waits for a decision
    Given a tool with policy "APPROVAL"
    When a turn calls the tool
    Then the call waits for approval
    And the tool runs only after approval

  @C16
  Scenario: Agent events are structured CloudEvents
    When a turn completes
    Then AgentEvents of types "message", "tool_call" and "state" are available in order

  @C17
  Scenario: A sub-agent is a child session
    When a turn starts a sub-agent
    Then a child session linked to the parent exists

  @C18
  Scenario: Model and tool calls reuse the retry policy
    Given model calls use a RetryPolicy with max attempts 3
    When a model call fails twice with a retryable error
    Then the model call is retried and succeeds on attempt 3

  # C19-C24 Ops Insight
  @C19
  Scenario: Stuck executions are reported with a reason
    Given an execution has made no progress beyond the stuck threshold
    When stuck executions are requested
    Then the execution is listed with a neutral stuck reason

  @C20
  Scenario: Failures in a window are listed
    Given executions failed inside and outside the window
    When failures in the window are requested
    Then only failures inside the window are listed

  @C21
  Scenario: Queue health reports pollers and backlog
    When queue health is requested
    Then each queue reports active pollers, backlog and oldest ready job age

  @C22
  Scenario: Execution history is readable for diagnosis
    When execution history is requested for an execution
    Then the neutral execution events are returned

  @C23
  Scenario: Only allow-listed scopes are readable
    When readable scopes are requested
    Then only allow-listed scopes are returned

  @C24
  Scenario: Ops Insight is read-only by default and audited
    When a mutating operation is requested through Ops Insight
    Then it is refused with "ReadOnlyViolation"
    And the refusal is audited

  # C25-C26 Knowledge Pack
  @C25
  Scenario: Knowledge packs are versioned and split into generic and adapter parts
    When knowledge packs are listed
    Then a generic pack and an adapter-specific pack are listed with versions

  @C26
  Scenario: Order context contains the generic pack and the active adapter pack
    When context for an order is requested
    Then it contains the generic pack and the pack of the active adapter

  # P1 IDEM
  @IDEM
  Scenario: A duplicate idempotency key returns the original result
    Given a flow start with idempotency key "idem-1" and payload "A" returned execution "e-1"
    When a flow start with idempotency key "idem-1" and payload "A" is sent again
    Then execution "e-1" is returned
    And no second execution is created

  @IDEM
  Scenario: A reused idempotency key with a conflicting payload is rejected
    Given a job submit with idempotency key "idem-2" and payload "A" succeeded
    When a job submit with idempotency key "idem-2" and payload "B" is sent
    Then the request is rejected with "IdempotencyConflict"
    And the original job is unchanged

  @IDEM
  Scenario: A command without an idempotency key is rejected
    When a turn is sent without an idempotency key
    Then the request is rejected with "IdempotencyKeyRequired"

  # P2 AUTHZ-as-resource
  @AUTHZ
  Scenario: An agent without the permission is denied and the denial is audited
    Given agent "agent-x" has no allow policy for action "start" on resource "flow:payroll"
    When "agent-x" starts flow "payroll"
    Then the request is denied
    And an audit record contains principal "agent-x", action "start", resource "flow:payroll" and decision "deny"

  @AUTHZ
  Scenario: Deny by default
    Given no policy matches principal "agent-y", action "approve" and resource "approval:17"
    When "agent-y" approves "approval:17"
    Then the request is denied

  @AUTHZ
  Scenario: Least-privilege agent can act only on its granted resources
    Given agent "agent-z" is allowed action "submit" on resource "job:reports/*"
    When "agent-z" submits a job on resource "job:reports/daily"
    Then the request is allowed and audited
    When "agent-z" submits a job on resource "job:payments/refund"
    Then the request is denied and audited

  # P3 EPOCH / fencing
  @EPOCH
  Scenario: A stale-epoch worker's completion is rejected after lease takeover
    Given worker "w1" holds job "lease-1" with epoch 4
    When the lease expires and worker "w2" takes over job "lease-1" with epoch 5
    And worker "w1" writes completion for job "lease-1" with epoch 4
    Then the write is rejected with "StaleEpoch"
    And the job state reflects worker "w2"

  @EPOCH
  Scenario: Events carry the producer epoch and stale-epoch events are ignored
    Given the current epoch of job "lease-1" is 5
    When an event produced with epoch 4 arrives
    Then the event does not change state
    And the event is recorded for audit

  @EPOCH
  Scenario: Ownership does not depend on wall-clock time
    Given worker "w1" holds a lease with epoch 7
    When the wall clock of worker "w1" jumps forward by 1 hour
    Then ownership is still decided by epoch and lease state in storage

  # Event bus
  @eventbus
  Scenario: A Kafka consumer replay is deduplicated
    Given the event bus adapter is "kafka"
    And a consumer processed event "evt-10"
    When the consumer replays event "evt-10" after a restart
    Then the event is recognized by its event id
    And no side effect is repeated
    And the offset is committed manually after processing

  @eventbus
  Scenario: A rebalance mid-step causes no double side effect
    Given the event bus adapter is "kafka"
    And a consumer is processing event "evt-11" for flow "f-11"
    When a cooperative-sticky rebalance moves the partition to another consumer before the offset is committed
    Then event "evt-11" is processed again by the new owner
    And the idempotent consumer applies the side effect once

  @eventbus
  Scenario: Events keep order per flow or job
    Given events for flow "f-12" are published
    Then all events for "f-12" are in one partition keyed by "f-12"
    And the consumer sees them in sequence order

  @eventbus
  Scenario: A poison event goes to the dead-letter topic without blocking the partition
    Given event "evt-13" fails processing after bounded retries
    Then "evt-13" is moved to the dead-letter topic
    And later events in the partition are processed

  @eventbus
  Scenario: The default relay needs no broker
    Given the event bus adapter is "postgres-outbox"
    When a state change writes an event to the outbox
    Then the relay publishes the event at least once
    And consumers deduplicate by event id

  # Schema governance
  @schema
  Scenario: A schema-incompatible change fails CI
    Given a registered payload schema version 1
    When a backward-incompatible version 2 of the schema is proposed
    Then the backward-compatibility check fails
    And CI fails

  @schema
  Scenario: A backward-compatible schema change passes CI
    Given a registered payload schema version 1
    When a backward-compatible version 2 adding an optional field is proposed
    Then the backward-compatibility check passes

  # Redis
  @redis
  Scenario Outline: Redis failover degrades per policy without corrupting state
    Given the rate limit policy on Redis failure is "<policy>"
    When Redis becomes unavailable
    Then rate-limited requests are "<outcome>"
    And no job, flow, lease or ownership state is changed

    Examples:
      | policy | outcome |
      | deny   | denied  |
      | allow  | allowed |

  @redis
  Scenario: Redis is never the source of truth for leases or ownership
    When the architecture rules run
    Then leases, ownership claims, leader and deploy locks are stored only in Postgres or the engine with epoch fencing
    And no lock is taken through Redis
