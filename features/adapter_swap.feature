@adapter-swap @decoupling
Feature: Swap the engine adapter
  The domain, handlers and AOUI do not depend on any engine.

  Scenario Outline: The same acceptance suite passes on every adapter
    Given the active engine adapter is "<adapter>"
    When the contract TCK runs
    Then every TCK scenario passes or is reported as skipped by a declared missing capability

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: Engine imports are confined to the Temporal adapter
    When the ArchUnit rules run
    Then no class outside the Temporal adapter module depends on "io.temporal"
    And no domain class depends on Spring or on any adapter

  Scenario: Selecting the adapter is configuration
    When the configuration sets the engine to "inmemory"
    Then the application starts with the in-memory adapter
    And no Temporal client is created

  Scenario: An unsupported capability is reported, not emulated silently
    Given the active adapter does not declare capability "SEARCH_ATTRIBUTES"
    When a caller requests a search-attribute filter
    Then the request is rejected with "CapabilityNotSupported"
    And the capability list shows "SEARCH_ATTRIBUTES" as unsupported

  Scenario: The in-memory adapter proves the ports run without Temporal
    Given the application runs with the in-memory adapter and no Temporal server
    When a flow and a standalone job are executed
    Then both complete
