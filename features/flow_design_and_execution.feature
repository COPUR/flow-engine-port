@definitions @runtime @happy-path
Feature: Design and run a multi-step flow from the UI
  Flows are created in AOUI as engine-neutral definitions and executed by the active adapter.

  Background:
    Given the handler registry contains "fetch-data", "transform-data" and "store-result"
    And the active engine adapter is "<adapter>"

  Scenario Outline: Publish a flow definition from the designer
    When the designer saves a flow "daily-report" with steps "fetch-data", "transform-data", "store-result"
    And the designer validates the flow
    And the designer publishes the flow
    Then version 1 of "daily-report" is published and immutable
    And a "DefinitionPublished" event is recorded

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario Outline: Run a published flow to completion
    Given version 1 of "daily-report" is published
    When a user starts "daily-report" with idempotency key "run-001"
    Then the flow execution completes
    And the steps ran in the order "fetch-data", "transform-data", "store-result"
    And the execution history contains "FlowStarted", "StepCompleted" for each step and "FlowCompleted"

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: A definition with an unregistered handler is rejected at publication
    When the designer saves a flow "broken" with step "does-not-exist"
    And the designer publishes the flow
    Then publication is rejected with "UnknownHandler"
    And no version of "broken" is published

  Scenario: A running execution stays on the version it started with
    Given an execution of "daily-report" version 1 is running
    When version 2 of "daily-report" is published
    Then the running execution continues on version 1

  Scenario Outline: Signal, update and timer inside a flow
    Given a flow "approval-flow" waits for signal "documents-ready" and then starts a durable timer of 1 hour
    And an execution of "approval-flow" is running
    When the signal "documents-ready" is sent
    And an update "change-priority" with a valid payload is sent
    Then the update returns its result synchronously
    When an update "change-priority" with an invalid payload is sent
    Then the update is rejected synchronously with "UpdateRejected"
    When the timer becomes due
    Then the flow continues after the timer

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |
