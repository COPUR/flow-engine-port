# Recovery and Business Continuity (EU DORA-aware)

**Stage:** `v_sketch`

## 1. Principles

- **Durability before acknowledgement.** A start, submit, signal or update is acknowledged only after the engine has persisted it.
- **At-least-once, idempotent handlers.** Recovery may re-run attempts; handlers must tolerate duplicates.
- **Resume, don't restart.** Lost heartbeats resume from the last checkpoint; interrupted turns resume from the last completed marker; flow state is rebuilt from events.
- **Engine independence.** Recovery procedures are written against ports, so they hold for any adapter; adapter-specific steps are listed separately.
- **Fail safe on missing data.** Ops Insight never reports healthy when it cannot read its backend.

## 2. Failure Scenarios and Recovery

| Scenario | Detection | Recovery | Data loss |
| :--- | :--- | :--- | :--- |
| API process crash | Health check, restart counter | Restart; clients retry with idempotency keys; duplicate starts deduplicated by JobId / flow idempotency key | None for acknowledged commands |
| Worker crash mid-job | Heartbeat timeout or lease expiry | Job re-queued; next attempt resumes from last checkpoint | At most work since last checkpoint |
| Worker crash mid-step | Same, plus flow event log | Step re-dispatched as a job; flow state folded from events | None for recorded steps |
| Engine unavailable | `EngineUnavailable` | Commands rejected as retryable; AOUI shows degraded state; resume when engine returns | None |
| Postgres outage (own engine, definition store, outbox) | Connection errors | Writes rejected as retryable; outbox drains after recovery; read models rebuilt from events | None for committed transactions |
| Temporal server outage (Temporal adapter) | Client errors | Same as engine unavailable; Temporal persists state and resumes on recovery | None |
| Timer dispatcher down | Overdue timers in Ops Insight (`TIMER_OVERDUE`) | On restart, fire all timers with `due_at <= now` in due order | None; timers fire late |
| Lost SSE connection | Client side | Reconnect with `Last-Event-ID` | None |
| Poison job (fails every attempt) | Attempts exhausted | Close `FAILED`; Ops Insight lists it in failures; operator decides re-drive with a new attempt lineage | None |
| Stuck execution | Ops Insight `stuckExecutions` | Reason-specific playbook: start workers (`NO_WORKER`), inspect backoff (`RETRY_BACKOFF`), notify approver (`WAITING_APPROVAL`), check leases (`LEASE_EXPIRED`) | None |
| Bad deployment | Error rate, TCK or smoke failure | Roll back to previous artifact; running executions continue (interpreter changes guarded by stable patch ids on Temporal; event schema versioning on own engine) | None |

## 3. Adapter Migration and Business Continuity

Switching engines (Temporal → own Java engine or another technology) is a continuity procedure:

1. Run the TCK on the target adapter; all scenarios green.
2. Pin running executions to the engine that started them; route new starts to the target engine by configuration.
3. Wait for pinned executions to finish, or migrate long-running ones explicitly with a recorded mapping.
4. Keep AOUI unchanged; deep links to the Temporal Web UI disappear when the Temporal adapter is inactive.
5. Roll back by routing new starts back to the previous engine while pinned executions finish.

## 4. Backup and Restore

- PostgreSQL (definition store, outbox, own engine tables): regular base backups plus WAL archiving; restore tested on a schedule.
- Temporal persistence: backed up according to the Temporal deployment's own procedure.
- Definitions are also versioned in Git through the design repository and export, so definitions can be restored independently.

## 5. EU DORA Alignment

| DORA theme | How this design addresses it |
| :--- | :--- |
| ICT risk management (Art. 5–16) | Documented exception list, capability flags, ArchUnit and TCK gates, audit log for Ops Insight |
| Incident detection and classification (Art. 17) | Ops Insight detects stuck executions, failures and unhealthy queues; incidents classified by reason |
| Response and recovery (Art. 11–12) | Recovery table above; rollback; engine migration procedure |
| Digital operational resilience testing (Art. 24–27) | TCK on every adapter, volume tests for fairness and leases, restore tests, failover drills between adapters |
| Third-party ICT risk (Art. 28–30) | No required third-party runtime service; engine is replaceable; Temporal is an adapter, not a dependency of the domain |
| Auditability | Append-only execution events and `ops_audit` records per Ops Insight call |

## 6. Continuity Targets

See [COE_THRESHOLDS.md](COE_THRESHOLDS.md) for RPO/RTO and resilience thresholds.
