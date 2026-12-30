@PLT-803 @idea-intake @v-draft
Feature: Enrich the flow-engine-port idea (v_sketch) into v_draft
  The orchestrator ingests COPUR/flow-engine-port at tag v_sketch as an idea and enriches it into v_draft.

  Scenario: Sketch artifacts are validated and enriched into v_draft
    Given the idea repository COPUR/flow-engine-port at tag "v_sketch"
    When the approved idea order PLT-803 is processed
    Then a v_draft package is produced in COPUR/flow-engine-port

  Scenario: Each sketch feature file is carried into v_draft with concrete rules
    Given the 9 sketch feature files
    When the v_draft is produced
    Then each sketch feature file is covered by v_draft scenarios

  Scenario: Every concept row and principle keeps at least one TCK scenario
    When the v_draft is produced
    Then every concept row C1 to C26 and principles IDEM, AUTHZ-as-resource and EPOCH/fencing have at least one TCK scenario

  Scenario: Open design choices are resolved or explicitly deferred
    When the v_draft is produced
    Then every open design choice has a decision with rationale or is deferred to v0.1

  Scenario: Missing sketch tag blocks enrichment
    Given the tag "v_sketch" is missing
    When the idea order is processed
    Then enrichment does not start and the failure is recorded

  Scenario: Sketch commit differs from the pinned commit
    Given tag "v_sketch" points to a commit other than the pinned commit
    When the idea order is processed
    Then the difference is recorded before enrichment

  Scenario: Temporal, Kafka or Redis coupling introduced into the domain is rejected
    When the v_draft makes the domain depend on Temporal, Kafka or Redis
    Then the v_draft is rejected

  Scenario: Required design document missing
    When a required v_draft document is missing or empty
    Then the v_draft is rejected

  Scenario: Gherkin that does not parse
    When a v_draft feature file does not parse
    Then the v_draft is rejected

  Scenario: Target repository unavailable to the delivery App
    Given COPUR/flow-engine-port is not writable
    When the v_draft is published
    Then the failure is recorded and no partial delivery is reported

  Scenario: Anonymity violation
    When the v_draft contains a personal name, location or host path
    Then the v_draft is rejected

  Scenario: New runtime dependency introduced
    When the v_draft adds a required runtime dependency
    Then the v_draft is rejected

  Scenario: Version pins drift from the version rule
    When a pinned version is not the latest stable or is floating
    Then the v_draft is rejected

  Scenario: Re-running intake for the same card does not create a second v_draft
    Given a v_draft pull request for PLT-803 already exists
    When intake runs again for PLT-803
    Then the existing branch and pull request are reused

  Scenario: Tag v_draft is created once
    When the v_draft is accepted
    Then tag "v_draft" exists once
