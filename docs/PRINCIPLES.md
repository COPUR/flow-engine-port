# Cross-Cutting Principles

**Stage:** `v_sketch`

Three principles apply to every bounded context, every port and every adapter. Each is part of the shared contract TCK ([features/tck_contract.feature](../features/tck_contract.feature)), so the Temporal adapter, the in-memory adapter and later the own Java engine must all pass them.

## P1. IDEM — Idempotency everywhere

**Rule.** Every command, job, flow start, turn and side effect carries an **idempotency key**.

- Replaying a request with the same key and the same payload returns the **original result**; the operation is not executed again.
- Reusing a key with a **different payload** is rejected with `IdempotencyConflict`; nothing changes.
- Keys are scoped by namespace and operation type, and retained for a configured retention window.
- Handlers receive their idempotency key in the handler context and use it for side effects (see at-least-once semantics in [CONCEPTS.md](CONCEPTS.md)).

| Aspect | Temporal adapter | Own Java engine on Postgres |
| :--- | :--- | :--- |
| Flow start | Workflow ID = idempotency key, with the workflow-ID reuse and conflict policies set to reject or return the existing run; plus our own key record | Unique index on `(namespace, idempotency_key)` in `flow_executions` |
| Job submit | Activity ID = JobId (or idempotency key), with Activity ID conflict/reuse policy; plus our own key record | Partial unique index on `(namespace, job_id)` |
| Signals, updates, turns, approvals | Our own idempotency record, checked before the signal or update is sent; updates also carry an update id | Unique index on `(scope, idempotency_key)` in `idempotency_records` |
| Payload check | Store a payload hash with the key; mismatch → `IdempotencyConflict` | Same: `payload_hash` column compared on conflict |
| Side effects | Handler passes the key to downstream systems | Same |

Temporal's ID policies deduplicate **running or retained executions**; they do not compare payloads and do not cover every command. The adapter therefore keeps our own idempotency record (key, payload hash, original result) for every command, and uses the engine's ID policies as an additional guard.

## P2. AUTHZ-as-resource — Authorization on named resources

**Rule.** Every flow, job, tool, approval and family is a **named resource**.

- Policy is **data**: rules of the form `(principal or role, action, resource pattern, effect)`, versioned and loaded from configuration or storage, not hardcoded.
- **Deny by default:** no matching allow rule means denied.
- **Agents are least-privilege principals:** each agent identity gets only the actions and resources its role needs.
- **Ops Insight is read-only by default**; mutating operations need an explicit policy grant.
- **Every decision is audited**: principal, action, resource, decision, policy version, time and correlation id.

| Aspect | Temporal adapter | Own Java engine on Postgres |
| :--- | :--- | :--- |
| Enforcement point | Flow Engine API and application services, before any port call; the engine is never the policy decision point | Same enforcement point |
| Resource naming | Neutral names (`flow:<definition>`, `job:<queue>/<handler>`, `tool:<name>`, `approval:<id>`, `family:<name>`), independent of Temporal namespaces | Same names |
| Policy storage | `authz_policies` table (or versioned policy files) in our Postgres store | Same |
| Audit | `authz_audit` table, written for allow and deny | Same |
| Ops Insight | Read-only actions allowed by default for reader roles; scope allow-list applied | Same |

Because authorization is enforced above the ports, it behaves identically on every adapter.

## P3. EPOCH / fencing — Monotonic ownership

**Rule.** Every lease, ownership claim, leader, deploy lock and config generation carries a **monotonic epoch**.

- Taking ownership increments the epoch.
- **Storage rejects stale-epoch writes**: a write whose epoch is lower than the current epoch of the resource is rejected with `StaleEpoch`.
- **Events carry the producer's epoch**, so consumers can ignore events from fenced-out producers.
- **Wall-clock time is never used for ordering or ownership.** Clocks are used only for durations (timeouts, lease length measured by the storage clock or engine timers), never to decide who owns a resource or which write is newer.

| Aspect | Temporal adapter | Own Java engine on Postgres |
| :--- | :--- | :--- |
| Job lease | Temporal owns activity attempt ownership; the adapter adds a fencing epoch per job attempt in our store for handler side effects | `jobs.epoch` incremented on every claim or lease takeover |
| Completion write | Handler side effects and completion records written with the attempt epoch; stale epoch rejected by our store | `UPDATE jobs SET ... WHERE id = ? AND epoch = ?` (conditional update); 0 rows → `StaleEpoch` |
| Leader / dispatcher | Our own leader record with epoch for components outside Temporal (outbox publisher, insight collector) | Leader row with epoch; conditional update on takeover |
| Deploy lock and config generation | Deploy lock row and config generation counter with epochs in our store | Same |
| Event ordering | Sequence numbers and epochs, not timestamps | Event `sequence` per execution and producer epoch |
| Events | CloudEvents extension attribute `epoch` | Same |

## Exceptions added by these principles

| Code | Condition | Handling |
| :--- | :--- | :--- |
| EX-035 | Same idempotency key with a different payload | Reject `IdempotencyConflict`; original result unchanged |
| EX-036 | Command without an idempotency key | Reject `IdempotencyKeyRequired` |
| EX-037 | No matching allow policy | Deny; audit the denial |
| EX-038 | Write with a stale epoch | Reject `StaleEpoch`; producer stops acting as owner |
| EX-039 | Event from a fenced-out producer epoch | Ignore for state; record for audit |
