@recovery
Feature: Failure and recovery
  Recovery keeps durability, resumes from checkpoints and never reports success on partial persistence.

  Scenario Outline: Retry a failing job with backoff
    Given the active engine adapter is "<adapter>"
    And a job "import-1" with RetryPolicy initial interval 1 second, backoff coefficient 2, max interval 10 seconds and max attempts 4
    When the handler fails with a retryable error on attempts 1 and 2
    And the handler succeeds on attempt 3
    Then the job completes on attempt 3
    And retries were scheduled with increasing delays capped at 10 seconds

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: A non-retryable error stops retries
    Given a job "import-2" whose RetryPolicy lists "ValidationError" as non-retryable
    When the handler fails with "ValidationError"
    Then the job closes as "FAILED"
    And no retry is scheduled

  Scenario Outline: Resume from the last checkpoint after a worker crash
    Given the active engine adapter is "<adapter>"
    And job "export-9" recorded checkpoint "part-3" in its last heartbeat
    When the worker running "export-9" crashes
    And the lease or heartbeat timeout expires
    Then the job is dispatched again
    And the next attempt receives checkpoint "part-3"

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: Engine unavailable rejects commands as retryable
    Given the active engine is unavailable
    When a user starts a flow
    Then the request is rejected with "EngineUnavailable" marked retryable
    And no partial execution is created

  Scenario: Timers fire after the dispatcher restarts
    Given a durable timer became due while the timer dispatcher was down
    When the timer dispatcher restarts
    Then the overdue timer fires
    And the waiting flow continues

  Scenario: SSE client reconnects without losing events
    Given an AOUI client received events up to sequence 120
    When the connection drops and the client reconnects with Last-Event-ID 120
    Then the stream resumes at sequence 121

  Scenario: Switch engines without losing running executions
    Given executions are running on the Temporal adapter
    And the target adapter passes the contract TCK
    When new starts are routed to the target adapter
    Then running executions finish on the Temporal adapter
    And new executions start on the target adapter
    And AOUI shows both without changes
