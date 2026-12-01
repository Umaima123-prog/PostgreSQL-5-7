# Part 2: Regression test for a failure case (oversell race)

## Failure case

Two sessions try to reserve the same stock at the same time:

- Warehouse `T-RegRace` has **5 units** of SKU-001.
- **Session A** reserves **4** and keeps its transaction open (it holds the
  `FOR UPDATE` lock on the inventory row).
- **Session B** asks for **4** of the same product while A is still open.

Correct behaviour: B waits for A's lock. After A commits, B sees `reserved = 4`
and is rejected with
`insufficient stock for product 1: requested 4, available 1`.

The test protects the locking in `reserve_stock()` (`migrations/004_reserve_stock.sql`).
If someone later removes `FOR UPDATE`, checks availability before taking the
lock, or reorders the steps, B would either succeed (oversell) or fail with a
different error (a `CHECK` violation). The test reports both as FAIL.

## Expected final stock

| warehouse | sku | on_hand | reserved | available |
|---|---|---:|---:|---:|
| T-RegRace | SKU-001 | **5** | **4** | **1** |

There must be exactly one reservation, `t-reg-a` (pending, 4 units), and no
`t-reg-b`. `inventory.reserved` must equal the sum of pending reservation lines.

## Files

| File | Purpose |
|---|---|
| `reg_setup.sql` | Creates `T-RegRace` with on_hand 5, reserved 0 |
| `reg_session_a.sql` | **Session A:** `BEGIN`, reserve 4, hold the lock 5 s, `COMMIT` |
| `reg_session_b.sql` | **Session B:** reserve 4 while A is open; checks it fails with the exact expected error and prints `PASS (session B)` or `FAIL` |
| `reg_check.sql` | Compares the final stock with the expected values; prints `PASS` or stops with `ERROR: FAIL: ...` |
| `run_regression.ps1` | Runs everything with the right timing; prints `REGRESSION PASSED` / `REGRESSION FAILED` (exit code 0 / 1) |
| `results/regression_run.txt` | Output of a passing run |
| `results/negative_check.txt` | Proof that the test can fail (B run without A, so its reservation succeeds) |

## How to run

Automatic (one command, from the project folder):

```powershell
powershell -ExecutionPolicy Bypass -File task2_regression\run_regression.ps1
```

Manual (two VS Code terminals):

```powershell
# terminal 1
psql -p 5433 -U postgres -d warehouse_training -f task2_regression\reg_setup.sql
psql -p 5433 -U postgres -d warehouse_training -f task2_regression\reg_session_a.sql
# terminal 2: start within 5 seconds, while A is sleeping
psql -p 5433 -U postgres -d warehouse_training -f task2_regression\reg_session_b.sql
# after both finish, in either terminal
psql -p 5433 -U postgres -d warehouse_training -f task2_regression\reg_check.sql
```

If B prints a warning that it did not wait for A, the two sessions did not
overlap. Start B sooner and run again.

## Result

Passing run, from `results/regression_run.txt`:

- Session A reserved 4 units (reservation 50022) and committed at 13:57:34.581.
- Session B started at 13:57:30.961, **waited 3.62 s** for A's lock, then:
  `PASS (session B): rejected ... insufficient stock for product 1: requested 4, available 1`
- Final check: on_hand 5, reserved 4, available 1, only `t-reg-a`:
  `PASS: final stock on_hand 5, reserved 4, available 1; only t-reg-a exists`
- `REGRESSION PASSED`

Negative check, from `results/negative_check.txt`: when B runs without A, its
reservation goes through. B prints `FAIL (session B): t-reg-b was reserved`
and the final check stops with
`ERROR: FAIL: expected only reservation t-reg-a:pending, got t-reg-b:pending`
(psql exit code 3). This shows the test reports a broken result instead of
always passing.

## Cleanup

Run `cleanup.sql` in the project folder. It removes `T-RegRace` together with
the other `T-%` test warehouses.
