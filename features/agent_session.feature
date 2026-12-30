@agent-session
Feature: Durable agent sessions
  An AgentSession is a flow type with resumable turns, tool policies, approvals, sub-agents and a structured event stream.

  Scenario Outline: Run a turn with a model call and tool calls
    Given the active engine adapter is "<adapter>"
    And an agent session is open
    When the user sends a message
    Then a turn runs the model call, executes allowed tool calls and returns a reply
    And AgentEvents "message", "tool_call" and "state" are recorded as CloudEvents

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: Every model call in a turn goes through model and effort routing
    When a turn makes a model call
    Then the model and effort are selected by the model routing governor
    And the routing decision is recorded

  Scenario Outline: A tool that requires approval waits for a human
    Given tool "delete-record" has ToolPolicy "APPROVAL"
    When a turn requests "delete-record"
    Then an AwaitApproval is created
    And the tool is not executed
    When an approver approves the request
    Then the tool is executed
    And the approval decision is recorded as an AgentEvent

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: A forbidden tool is not executed
    Given tool "drop-database" has ToolPolicy "FORBIDDEN"
    When a turn requests "drop-database"
    Then the tool call fails with "ToolForbidden"
    And the refusal is recorded

  Scenario: An approval that expires is not executed
    Given a tool approval is pending with a deadline
    When the deadline passes without a decision
    Then the approval resolves "EXPIRED"
    And the tool is not executed

  Scenario Outline: Resume a turn after a crash without repeating completed calls
    Given a turn completed its model call and first tool call
    When the worker crashes
    Then the turn resumes from the last completed marker
    And the completed model call and tool call are not repeated

    Examples:
      | adapter   |
      | inmemory  |
      | temporal  |

  Scenario: A sub-agent runs as a child session
    When a turn starts sub-agent "reviewer"
    Then a child session linked to the parent is created
    And the parent receives "subagent" AgentEvents
