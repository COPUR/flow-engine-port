@aoui @visualization
Feature: Visualize flows, jobs and agent sessions in AOUI
  AOUI uses only the Flow Engine REST and SSE API and the engine-neutral event model.

  Scenario: AOUI lists executions from the neutral API
    When AOUI opens the executions list
    Then it calls "GET /api/v1/executions"
    And it does not call any engine directly

  Scenario: AOUI shows a live step timeline
    Given AOUI shows execution "daily-report-001"
    When the step "transform-data" completes
    Then AOUI receives a "StepCompleted" CloudEvent over SSE
    And the timeline marks "transform-data" as completed

  Scenario: AOUI shows standalone jobs with attempts and checkpoints
    Given job "export-9" was retried once and resumed from checkpoint "part-3"
    When AOUI opens job "export-9"
    Then AOUI shows 2 attempts and checkpoint "part-3"

  Scenario: Temporal Web UI deep link only while the Temporal adapter is active
    Given the active adapter declares capability "DEEP_LINKS"
    When AOUI opens an execution
    Then AOUI shows a deep link to the Temporal Web UI for that execution
    When the active adapter does not declare capability "DEEP_LINKS"
    Then AOUI shows no engine deep link

  Scenario: AOUI renders agent sessions in agent language
    Given an agent session with turns, tool calls, an approval and a sub-agent
    When AOUI opens the session
    Then AOUI shows turns, messages, tool calls, approvals and sub-agents
    And it does not show engine-specific terms

  Scenario: AOUI shows stuck executions found by Ops Insight
    Given Ops Insight reports execution "flow-77" stuck with reason "NO_WORKER"
    When AOUI opens the operations view
    Then AOUI shows "flow-77" with reason "NO_WORKER"
