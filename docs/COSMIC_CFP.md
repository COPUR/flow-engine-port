# COSMIC Size Estimate

**Stage:** `v_sketch`
**Method:** COSMIC Function Points (CFP), ISO 19761.

Functional size of the product described by this sketch, counted as data movements per functional process: Entry (E), Exit (X), Read (R), Write (W). Each movement counts 1 CFP. CFP measures functional size only; it excludes technical and non-functional effort and is not an effort estimate. For processes 1–41, adapter implementations of the same functional process are not counted twice, because CFP counts user-visible functionality, not implementations. The TCK, ArchUnit rules and volume tests are quality measures and are not counted.

| # | Functional process | Trigger | E | X | R | W | CFP |
|---|---|---|---|---|---|---|---|
| 1 | Save draft flow or job definition | Designer saves a draft | 1 | 1 | 1 | 1 | 4 |
| 2 | Validate definition | Designer requests validation | 1 | 1 | 2 | 0 | 4 |
| 3 | Publish definition version | Designer publishes | 1 | 1 | 1 | 1 | 4 |
| 4 | List definitions and versions | Designer opens catalog | 1 | 1 | 1 | 0 | 3 |
| 5 | Start flow | User or schedule starts a flow | 1 | 1 | 1 | 1 | 4 |
| 6 | Signal flow | External signal | 1 | 1 | 1 | 1 | 4 |
| 7 | Update flow (validated, synchronous) | Update request | 1 | 1 | 2 | 1 | 5 |
| 8 | Query flow state | Query | 1 | 1 | 1 | 0 | 3 |
| 9 | Cancel flow | Cancel request | 1 | 1 | 1 | 1 | 4 |
| 10 | Execute step | Step dispatched by runtime | 1 | 1 | 1 | 2 | 5 |
| 11 | Fire durable timer | Timer due | 1 | 1 | 1 | 1 | 4 |
| 12 | Decide approval (AwaitApproval) | Approval or deadline | 1 | 1 | 1 | 1 | 4 |
| 13 | Submit standalone job | Client submits job | 1 | 1 | 1 | 1 | 4 |
| 14 | Describe job | Client asks status | 1 | 1 | 1 | 0 | 3 |
| 15 | Get job result | Client waits for result | 1 | 1 | 1 | 0 | 3 |
| 16 | Cancel job | Cancel request | 1 | 1 | 1 | 1 | 4 |
| 17 | Claim and dispatch job (queue, priority, fairness) | Worker poll | 1 | 1 | 2 | 1 | 5 |
| 18 | Record heartbeat with checkpoint | Worker heartbeat | 1 | 1 | 1 | 1 | 4 |
| 19 | Recover expired lease | Lease sweeper | 1 | 1 | 1 | 1 | 4 |
| 20 | Apply retry policy | Attempt failed | 1 | 1 | 1 | 1 | 4 |
| 21 | Enforce timeouts | Timeout sweeper | 1 | 1 | 1 | 1 | 4 |
| 22 | Create schedule | User creates schedule | 1 | 1 | 1 | 1 | 4 |
| 23 | Pause, resume or delete schedule | User changes schedule | 1 | 1 | 1 | 1 | 4 |
| 24 | Fire schedule | Schedule due | 1 | 1 | 1 | 1 | 4 |
| 25 | Read execution history | AOUI opens history | 1 | 1 | 1 | 0 | 3 |
| 26 | List executions | AOUI opens list | 1 | 1 | 1 | 0 | 3 |
| 27 | Stream execution events (SSE) | AOUI subscribes | 1 | 1 | 1 | 0 | 3 |
| 28 | Read capabilities and deep links | AOUI asks capabilities | 1 | 1 | 1 | 0 | 3 |
| 29 | Open agent session | User opens session | 1 | 1 | 0 | 1 | 3 |
| 30 | Run turn (input, model call, tool calls, reply) | User message | 1 | 1 | 2 | 2 | 6 |
| 31 | Resume interrupted turn | Worker restart | 1 | 1 | 1 | 1 | 4 |
| 32 | Approve or reject tool call | Human decision | 1 | 1 | 1 | 1 | 4 |
| 33 | Start sub-agent | Turn delegates | 1 | 1 | 1 | 1 | 4 |
| 34 | Stream agent events | AOUI subscribes | 1 | 1 | 1 | 0 | 3 |
| 35 | Find stuck executions | Ops query | 1 | 1 | 3 | 1 | 6 |
| 36 | List failures in window | Ops query | 1 | 1 | 2 | 1 | 5 |
| 37 | Report queue health | Ops query | 1 | 1 | 2 | 1 | 5 |
| 38 | Read execution history for diagnosis | Ops query | 1 | 1 | 1 | 1 | 4 |
| 39 | List readable scopes | Ops query | 1 | 1 | 1 | 1 | 4 |
| 40 | List knowledge packs | Order requests context | 1 | 1 | 1 | 0 | 3 |
| 41 | Attach knowledge context to order | Order dispatch | 1 | 1 | 2 | 1 | 5 |
| 42 | Claim job with lease and epoch (Postgres runtime) | Worker poll | 1 | 1 | 2 | 1 | 5 |
| 43 | Take over expired lease with epoch bump (Postgres runtime) | Lease sweeper | 1 | 1 | 1 | 2 | 5 |
| 44 | Dispatch ready jobs by fairness rotation (Postgres runtime) | Dispatcher round | 1 | 1 | 2 | 1 | 5 |
| 45 | Advance event-sourced step state machine (Postgres runtime) | Step event recorded | 1 | 1 | 1 | 2 | 5 |
| 46 | Fire due timers (Postgres runtime) | Timer dispatcher tick | 1 | 1 | 1 | 1 | 4 |
| 47 | Project Temporal history into own ExecutionHistory | Temporal history event | 1 | 1 | 1 | 1 | 4 |
| 48 | Route execution by flow definition version at cutover | Flow start during migration | 1 | 1 | 2 | 1 | 5 |
| 49 | Replay own log into target engine during migration | Migration started | 1 | 1 | 1 | 1 | 4 |
| | **Total** | | **49** | **49** | **60** | **42** | **200 CFP** |

## By area

- Definitions and runtime (1–12): flows, steps, signals, updates, timers, approvals.
- Jobs (13–21): standalone jobs, queue dispatch, fairness, heartbeats, leases, retries, timeouts.
- Scheduling (22–24).
- History and capabilities (25–28).
- Agent Session (29–34).
- Ops Insight (35–39), including the audit write on every call.
- Knowledge Pack (40–41).
- Own Postgres runtime adapter, history projection and engine migration (42–49), added for the v0.1 two-runtime TCK matrix (ADR-0002). Unlike the adapter-neutral processes 1–41, these are functional processes of the own runtime and migration; they are counted because v0.1 must deliver the Postgres runtime.

## Notes

- Counts are a `v_sketch` approximation at the level of functional processes identified so far; `v_draft` refines them against the enriched scenarios.
- Effort estimation from CFP requires local calibration (Effort = β0 + β1 × CFP) on historical data and is not provided here.
