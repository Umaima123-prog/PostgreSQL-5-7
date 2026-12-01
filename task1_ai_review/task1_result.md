# Task 1: AI Review of a Transaction

## 1. Transaction reviewed

`reserve_stock(p_request_id, p_warehouse_id, p_lines)` in `migrations/004_reserve_stock.sql`.

Its idempotency logic works in two steps:

1. `INSERT INTO reservations ... ON CONFLICT (request_id) DO NOTHING RETURNING id`
2. If nothing was inserted, `SELECT` the existing row, compare `payload_hash`, and either replay (`replayed = true`) or raise an error.

## 2. AI suggestion

> This is a "check-then-act" pattern. If two calls with the same `request_id`
> arrive at the same moment (for example a client retry after a network
> timeout), both may pass the `ON CONFLICT` check before either commits. Both
> would then lock inventory and hold stock, so the order is reserved twice.
> Suggested fix: take `pg_advisory_xact_lock(hashtext(p_request_id))` at the
> start of the function, or run it under `SERIALIZABLE` isolation.

**Why it matters:** `request_id` exists to make retries safe. If a retry that
overlaps the original call could hold stock again, the idempotency guarantee
would fail in exactly the situation it is meant for, and available stock would
be understated.

## 3. How it was tested

Two real `psql` sessions overlap on purpose against `warehouse_training`
(PostgreSQL 18, port 5433):

- **Session A** calls `reserve_stock` for 4 x SKU-001, then keeps its
  transaction **open for 6 seconds** (`pg_sleep`) before `COMMIT` or `ROLLBACK`.
  This forces the worst case: A's reservation row exists but is not committed.
- **Session B** starts 1.5 s later and calls `reserve_stock` with the **same
  `request_id`**.
- A **monitor** session reads `pg_stat_activity` and `pg_locks` while B is running.
- A **verify** step checks the final reservations and stock.

The test warehouse `T-AIReview` starts at on_hand 10, reserved 0 for each scenario.

| File | Purpose |
|---|---|
| `task1_setup.sql` | Resets the test warehouse `T-AIReview` (10 x SKU-001) |
| `task1_session_a.sql` | Session A: reserve, keep the transaction open 6 s, then `:action` |
| `task1_session_b.sql` | Session B: retry with the same request id (`:qty` 4 or 3) |
| `task1_monitor.sql` | Shows what B waits on and which session blocks it |
| `task1_verify.sql` | Final reservations, stock, and a consistency check |
| `run_task1.ps1` | Runs the three scenarios with the right timing |
| `results/scenario_*.txt` | Captured output of each scenario |

Run it with:

```powershell
powershell -ExecutionPolicy Bypass -File task1_ai_review\run_task1.ps1
```

## 4. Results

| Scenario | Session B result | Final state |
|---|---|---|
| 1. Same payload, A commits | Waited **4.4 s**, then returned reservation **50010** with `replayed = t` (A's reservation) | 1 reservation, reserved **4**, available 6 |
| 2. Same payload, A rolls back | Waited **4.6 s**, then created a new reservation **50013** with `replayed = f` | 1 reservation, reserved 4, available 6 |
| 3. Different payload (qty 3), A commits | Waited **4.4 s**, then `ERROR: request_id t-ai-mismatch was already used with a different payload` | 1 reservation (A's), reserved 4, available 6 |

In all three scenarios the monitor showed Session B blocked by Session A:

```
 session | state  | wait_event_type |  wait_event   | blocked_by
 task1_A | active | Timeout         | PgSleep       | {}
 task1_B | active | Lock            | transactionid | {A's pid}

 session |   locktype    |   mode    | granted
 task1_B | transactionid | ShareLock | f
```

The consistency check passed every time: `inventory.reserved` (4) equals the
sum of pending reservation lines (4).

In scenario 1, Session B returned at 13:37:44.727, about 30 ms after Session A
committed at 13:37:44.696. B never ran on stale data.

The missing id 50012 in scenario 2 is normal: A's rolled-back insert used up
that identity value, and PostgreSQL does not reuse identity values.

## 5. Explanation

PostgreSQL closes the race through the **unique index on `request_id`**. When
B's `INSERT ... ON CONFLICT` finds an index entry with the same key that
belongs to an uncommitted transaction, it cannot yet decide whether there is a
conflict. It therefore waits on A's transaction ID (the `ShareLock` on
`transactionid` above) until A finishes:

- **A commits:** the conflict is real, so `DO NOTHING` applies. The next
  `SELECT` (READ COMMITTED takes a new snapshot for each statement) sees A's
  row, the hashes match, and B replays without holding stock again.
- **A rolls back:** the conflicting row never existed, so B's insert goes
  ahead and B makes the reservation itself.
- **Different payload:** the hashes differ and B raises an error.

Because of this, only one transaction at a time can own a `request_id`. B's
"check" (the INSERT) cannot finish until A's "act" has committed or rolled back.

## 6. Verdict: **rejected**

The suggested race does not happen. It was tested in the worst-case timing,
and stock was held only once in every scenario. An advisory lock would repeat
what the unique constraint already does. `SERIALIZABLE` would add
serialization failures that callers would need to retry, without any benefit
here. Neither change should be made.

**Side observation (worth keeping):** B waited for as long as A kept its
transaction open. If a caller leaves a transaction open, the overlapping retry
waits too. The real risk is lock waits with no timeout, not double
reservation. A fix that fits would be
`ALTER FUNCTION reserve_stock(text, integer, jsonb) SET lock_timeout = '5s';`
so a stuck caller produces a clear, retryable error instead of an
indefinite wait.

## 7. Cleanup

The test leaves the `T-AIReview` warehouse in place. Run `cleanup.sql`, which
removes every `T-%` test warehouse with its inventory and reservations.
