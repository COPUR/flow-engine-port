---
pack: own-engine-rules
kind: adapter
adapter: java-engine
version: 0.1.0
stage: v_sketch
placement: Next to the own Java engine adapter (ADR-0001).
---

# Knowledge Pack: Own Java Engine Rules

1. PostgreSQL only; no broker or Redis.
2. Claim jobs with `FOR UPDATE SKIP LOCKED`; wake workers with `LISTEN`/`NOTIFY` plus a fallback poll.
3. Every running job holds a lease; heartbeats extend the lease and store the checkpoint.
4. Flow state is an event-sourced step state machine, not code replay.
5. State change, event append and outbox write happen in one transaction.
6. Fairness uses weighted round-robin per fairness key; verify with the fairness volume test.
7. Schema changes are forward-compatible migrations; event schemas are versioned.
