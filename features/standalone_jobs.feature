@jobs @happy-path
Feature: Create and run standalone jobs from the UI
  A standalone job is a single durable activity started without a flow.

  Scenario Outline: Submit a standalone job and read its result
    Given the handler "send-notification" is registered
    And the active engine adapter is "<adapter>"
    When a user submits job "notify-42" on queue "notifications" with handler "send-notification"
    Then the job is persisted before the submission is acknowledged
    And the job completes
    And the job result is available by JobId "notify-42"

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario Outline: The same handler runs as a job and as a step
    Given the handler "send-notification" is registered
    And the active engine adapter is "<adapter>"
    When "send-notification" runs as a standalone job
    And "send-notification" runs as a step of flow "daily-report"
    Then both runs use the same handler implementation
    And neither run requires changes to the handler

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: A job template created in the designer can be submitted repeatedly
    Given a job template "nightly-cleanup" with handler "cleanup"
    When the template is submitted with JobId "cleanup-2026-12-30"
    And the template is submitted with JobId "cleanup-2026-12-31"
    Then two separate jobs exist

  Scenario: Cancel a running job
    Given job "export-7" is running
    When the job is cancelled with reason "requested by operator"
    Then cancellation is delivered cooperatively at the next heartbeat
    And the job closes as "CANCELLED"
