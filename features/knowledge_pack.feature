@knowledge
Feature: Versioned knowledge packs as order context
  Generic rules plus adapter-specific notes are attached to orchestrator orders as context.

  Scenario: Attach generic and active-adapter packs to an order
    Given the active adapter is "temporal"
    When an order requests its knowledge context
    Then the generic flow and job rules pack is attached
    And the Temporal adapter rules pack is attached
    And the own-engine rules pack is not attached

  Scenario: Switch packs when the adapter changes
    Given the active adapter is "java-engine"
    When an order requests its knowledge context
    Then the own-engine rules pack is attached
    And the Temporal adapter rules pack is not attached

  Scenario: Packs are versioned
    When a pack is requested with version "0.1.0"
    Then that exact version is returned

  Scenario: A missing pack version falls back to the latest approved version
    When a pack is requested with an unknown version
    Then the latest approved version of that pack is attached
    And the substitution is recorded
