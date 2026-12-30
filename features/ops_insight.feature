@ops-insight @top-priority
Feature: Ops Insight finds stalls before the owner does
  Read-only by default, audited, allow-listed, exposed through MCP, the AOUI API and Telegram /status.

  Scenario Outline: Detect a stuck execution with its reason
    Given the active engine adapter is "<adapter>"
    And execution "flow-77" has ready steps but no active poller on its queue
    When stuck executions are requested
    Then "flow-77" is reported with reason "NO_WORKER"

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: List failures in a time window
    Given 3 executions failed in the last hour
    When failures in the last hour are requested
    Then 3 failures are returned

  Scenario Outline: Report queue health
    Given queue "notifications" has 25 ready jobs and 0 active pollers
    When queue health is requested
    Then "notifications" reports 0 active pollers and a backlog of 25

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario Outline: All three surfaces return the same insight
    When stuck executions are requested through the MCP server
    And stuck executions are requested through the AOUI API
    And stuck executions are requested through Telegram "/status"
    Then all three return the same result from OpsInsightPort

    Examples:
      | surface |
      | mcp     |
      | aoui    |
      | telegram |

  Scenario: A scope outside the allow-list is refused
    When an insight query targets a scope outside the allow-list
    Then the query is refused with "ScopeNotAllowed"
    And an audit record with outcome "denied" is written

  Scenario: Mutating operations are refused by default
    When a caller requests a mutating operation through Ops Insight
    Then the request is refused with "ReadOnlyViolation"
    And an audit record with outcome "denied" is written

  Scenario: Every insight call is audited
    When any insight query succeeds
    Then exactly one audit record is written with caller, surface, operation, scope, outcome and latency

  Scenario: Unreadable backend is never reported as healthy
    Given the insight backend cannot be read
    When queue health is requested
    Then the result is marked stale or "InsightUnavailable"
    And it is not reported as healthy

  Scenario: The read-only Temporal insight adapter serves the current Python orchestrator without code changes
    Given the current Python orchestrator runs on Temporal
    When Ops Insight reads its executions through the Temporal adapter
    Then stuck executions are reported
    And no Python orchestrator code is changed
