---
pack: temporal-adapter-rules
kind: adapter
adapter: temporal
version: 0.1.0
stage: v_sketch
placement: Next to the Temporal adapter (ADR-0001).
---

# Knowledge Pack: Temporal Adapter Rules

1. Workflow (interpreter) code must be **deterministic**: no wall-clock time, randomness, threads or direct I/O; use workflow time and activities.
2. Changes to interpreter logic must be safe for replay of running executions; use stable patch identifiers and test replay on running histories before release.
3. Keep Event History within size limits; long flows continue as new at defined boundaries.
4. Activities must heartbeat to receive cancellation.
5. Standalone Activities require Temporal Server 1.32.0 or later.
6. `io.temporal` imports are allowed only in the Temporal adapter module.
7. The Ops Insight Temporal adapter only reads Temporal.
