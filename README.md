# Exercises 5-7: Warehouse Stock Reservations

An order can reserve several products from one warehouse. A reservation can then ship or be cancelled. PostgreSQL keeps stock correct even when operations overlap.

Environment: Windows, PostgreSQL 18.7, `psql`, port 5433, database `warehouse_training`. It builds on the `products`, `warehouses` and `inventory` tables from Exercises 1-4.

**AI use:** Exercises 1-4 were done without AI and are in their own repository and commit (`PostgreSQL-1-4`, commit `3592042 Exercises 1-4: migrations and reports`). Exercises 5-7 (this project) were done with AI help, as allowed. The files in `setup/` are unchanged copies of the Exercise 1-4 schema and seed data, included only so this project can be built from an empty database.

## Files

| Path | Purpose |
|---|---|
| `setup/001_002_base_schema.sql` | `products`, `warehouses`, `inventory` (copied from Exercises 1-4) |
| `setup/seed.sql` | Seed data (copied from Exercises 1-4) |
| `migrations/003_create_reservations.sql` | `reservations` and `reservation_lines` tables |
| `migrations/004_reserve_stock.sql` | `reserve_stock()` function |
| `migrations/005_cancel_ship.sql` | `cancel_reservation()`, `ship_reservation()` and the view `stock_by_warehouse_sku` |
| `migrations/006_index_shipped_at.sql` | Exercise 6: partial index on `shipped_at` |
| `reports.sql` | The three Exercise 5 reports |
| `acceptance_tests.sql` | Single-session acceptance checks (test warehouses named `T-...`) |
| `cleanup.sql` | Removes the `T-...` test data |
| `perf_setup.sql` | Exercise 6: repeatable 50,000-reservation dataset (warehouses `P-...`) |
| `perf_report3.sql` | Exercise 6: `EXPLAIN (ANALYZE, BUFFERS)` of Report 3 |
| `perf_before.txt`, `perf_after.txt` | Exercise 6: query plans before and after the index |
| `PERFORMANCE.md` | Exercise 6: write-up of the plans |
| `task1_ai_review/` | Exercise 7.1: AI review, reproduced and rejected. Write-up: `task1_ai_review/task1_result.md` |
| `task2_regression/` | Exercise 7.2: oversell-race regression test with both sessions and the expected final stock. Details: `task2_regression/README.md` |
| [`docs/er_diagram.png`](docs/er_diagram.png) | ER diagram (constraints are described under [Schema](#schema)) |
| `.env.example` | Example connection settings (copy to `.env`, never commit `.env`) |

## Setup

All commands run in PowerShell from the project folder.

**1. psql on the PATH** (once per terminal, skip it if `psql --version` already works):

```powershell
$env:Path += ";C:\Program Files\PostgreSQL\18\bin"
psql --version
```

**2. Connection settings.** Copy `.env.example` to `.env`, put in your password, and load it into the terminal:

```powershell
Copy-Item .env.example .env        # then edit PGPASSWORD in .env
Get-Content .env | Where-Object { $_ -match '^\s*[^#].*=' } | ForEach-Object {
  $k, $v = $_ -split '=', 2; Set-Item "env:$($k.Trim())" $v.Trim() }
```

psql now reads `PGHOST`, `PGPORT`, `PGUSER`, `PGDATABASE` and `PGPASSWORD` from the environment. The full connect command is `psql -h localhost -p 5433 -U postgres -d warehouse_training`. (A `%APPDATA%\postgresql\pgpass.conf` file also works instead of `PGPASSWORD`.)

**3. Create the database** (skip it if `warehouse_training` already exists from Exercises 1-4):

```powershell
psql -d postgres -c "CREATE DATABASE warehouse_training;"
```

**4. Base schema and seed** (skip both if you already have the Exercise 1-4 tables):

```powershell
psql -v ON_ERROR_STOP=1 -f setup/001_002_base_schema.sql
psql -v ON_ERROR_STOP=1 -f setup/seed.sql
```

**5. Migrations** (in order):

```powershell
psql -v ON_ERROR_STOP=1 -f migrations/003_create_reservations.sql
psql -v ON_ERROR_STOP=1 -f migrations/004_reserve_stock.sql
psql -v ON_ERROR_STOP=1 -f migrations/005_cancel_ship.sql
psql -v ON_ERROR_STOP=1 -f migrations/006_index_shipped_at.sql
```

## Tests

```powershell
# Exercise 5 acceptance checks: each check is an assertion; the script stops with
# "ERROR: FAIL [...]" and a non-zero exit code on the first wrong result, and
# prints "ALL ACCEPTANCE CHECKS PASSED" only if every check passes
psql -f acceptance_tests.sql

# Exercise 5 race test, automated as a regression test (Exercise 7.2)
powershell -ExecutionPolicy Bypass -File task2_regression\run_regression.ps1

# Exercise 7.1 experiment: same request_id from two overlapping sessions
powershell -ExecutionPolicy Bypass -File task1_ai_review\run_task1.ps1

# Reports
psql -f reports.sql

# Remove the T-... test data
psql -f cleanup.sql
```

The race test can also be run by hand in two terminals. See [Race test](#race-test-two-psql-sessions) below and `task2_regression/README.md`.

**Exercise 6** (run after the migrations; for the "before" plan, drop the index first):

```powershell
psql -f perf_setup.sql
psql -c "DROP INDEX IF EXISTS reservations_shipped_at_idx;"
psql -f perf_report3.sql > perf_before.txt
psql -v ON_ERROR_STOP=1 -f migrations/006_index_shipped_at.sql
psql -c "ANALYZE reservations;"
psql -f perf_report3.sql > perf_after.txt
```

## Schema

![ER diagram](docs/er_diagram.png)

The diagram is also available as [`docs/er_diagram.png`](docs/er_diagram.png).

- `reservations`: `request_id` (unique), `warehouse_id`, `status` (`pending`, `shipped` or `cancelled`), `payload_hash`, `created_at`, `shipped_at`, `cancelled_at`.
- A `CHECK` constraint ties the status to the timestamps: pending has neither timestamp, shipped has `shipped_at`, cancelled has `cancelled_at`.
- `reservation_lines`: `quantity > 0` (`CHECK`), primary key `(reservation_id, product_id)`, so a product appears once per reservation.
- A line must reference real inventory for that warehouse through the foreign key `(warehouse_id, product_id)` to `inventory`. A second foreign key `(reservation_id, warehouse_id)` makes sure the line and its reservation belong to the same warehouse.
- A partial index on `created_at` for pending reservations speeds up the "old pending" report.

## Operations

- **Reserve (`reserve_stock`)**: holds every line atomically. If any line lacks available stock the function raises an error, and PostgreSQL rolls the whole function back, so no reservation row and no partial stock update remain.
- **Cancel (`cancel_reservation`)**: reduces `reserved` and leaves `on_hand` unchanged.
- **Ship (`ship_reservation`)**: reduces both `on_hand` and `reserved`, and sets `shipped_at`.
- Only `pending` reservations can ship or cancel. Anything else raises an error and changes no stock, so repeating an operation never changes stock twice.

## Locking, retries and limitations

### How overselling is prevented

Each inventory row is locked with `SELECT ... FOR UPDATE` first, and available stock is checked only after the lock is held, all inside one transaction. A second session that wants the same row waits, and after the first one commits it sees the updated `reserved` value. Without the lock, two sessions could both read the same available stock and both reserve it. The `CHECK (reserved <= on_hand)` constraint is a last safety net.

### Lock order

When a reservation touches several inventory rows, the rows are always locked in ascending `product_id` order. This is the same in `reserve_stock`, `cancel_reservation` and `ship_reservation`, so two requests can never wait on each other in a circle (no deadlock). Cancel and ship also lock the reservation row first. A racing or repeated call waits, then sees that the status is no longer `pending`, and fails without touching stock.

### Retries (request ID)

`request_id` is unique. `reserve_stock` first tries to insert the reservation with `ON CONFLICT DO NOTHING`.

- Same ID and same payload: the function returns the existing reservation (`replayed = true`) and does not hold stock again.
- Same ID and a different payload: it raises an error. The payload fingerprint (`payload_hash`) is an md5 of the warehouse and the sorted (product, quantity) pairs.
- Two calls with the same ID at the same moment are also safe. The second call waits on the unique index until the first commits (then replays) or rolls back (then reserves itself). This was tested in Exercise 7.1 (`task1_ai_review/task1_result.md`).
- A failed reservation (for example insufficient stock) leaves no row behind, so the client can retry it with the same ID.

### Limitations

- **No lock timeout inside the functions.** If a caller opens a transaction, reserves, and does not commit, every other reservation, cancel or ship for that product in that warehouse waits until it does. Callers should commit quickly and set `lock_timeout`. A possible fix is `ALTER FUNCTION reserve_stock(text, integer, jsonb) SET lock_timeout = '5s';` (and the same for cancel and ship).
- **A replay does not report the status.** Retrying a request ID whose reservation was later cancelled or shipped still returns `replayed = true`, although no stock is held for it any more.
- **One row per product and warehouse.** All reservations of the same SKU in the same warehouse queue on one inventory row. This is correct but limits throughput for very popular items.
- **One reservation per transaction.** An error inside `reserve_stock` aborts the caller's whole transaction, so earlier reservations in the same transaction are rolled back too. Call it in its own transaction or use a `SAVEPOINT`.
- **Report 3 and the Exercise 6 index.** Report 3 in `reports.sql` filters with a half-open range on the raw column (`shipped_at >= from_date 00:00 Karachi AND shipped_at < (to_date + 1) 00:00 Karachi`), the same form measured in `perf_report3.sql`, so it can use `reservations_shipped_at_idx`. Wrapping the column in an expression such as `(shipped_at AT TIME ZONE 'Asia/Karachi')::date BETWEEN ...` would select the same rows but prevent the index from being used.

## Reports (`reports.sql`)

1. Available stock by warehouse and SKU (view `stock_by_warehouse_sku`).
2. Pending reservations older than a supplied cutoff (default: now). Override it with `\set cutoff '2026-12-01 00:00:00+05'`.
3. Units shipped per day by warehouse and SKU within a date range (`\set from_date` and `\set to_date`).

**Time zone:** a day is a calendar day in `Asia/Karachi` (Pakistan Standard Time). `shipped_at` is stored as an absolute time and converted with `AT TIME ZONE 'Asia/Karachi'` before it is grouped by date.

## Acceptance checks

| Check | Result |
|---|---|
| 2. Race: 5 available, two overlapping requests of 4 | exactly one succeeds, the other fails with `insufficient stock`, 1 unit remains available |
| 3a. 10 on hand, reserve 3, cancel | after reserve: reserved 3, available 7. After cancel: availability back to 10 |
| 3b. 10 on hand, reserve 3, ship | on_hand 7, reserved 0 |
| 4a. One insufficient line | the whole reservation is rolled back, no reservation row exists, and the other warehouse's stock is unchanged |
| 4b. Retry with same ID and payload | the same reservation is returned, stock is held once |
| 4c. Same ID, different payload | rejected with an error |
| 4d. Ship after cancellation, cancel twice, ship twice | each one fails, stock unchanged |

### Race test (two `psql` sessions)

Run `acceptance_tests.sql` first (it creates `T-Race` with 5 units).

Session A:

```sql
BEGIN;
SELECT * FROM reserve_stock('t-race-a', (SELECT id FROM warehouses WHERE name = 'T-Race'), '[{"product_id":1,"quantity":4}]');
```

Session B (it waits because A holds the row lock):

```sql
SET lock_timeout = '60s';
SELECT * FROM reserve_stock('t-race-b', (SELECT id FROM warehouses WHERE name = 'T-Race'), '[{"product_id":1,"quantity":4}]');
```

Then `COMMIT;` in session A. Session B continues and fails with `insufficient stock for product 1: requested 4, available 1`. Final state: `T-Race` has on_hand 5, reserved 4, available 1, and only `t-race-a` exists.

The same test is saved as files with an automatic check of the final stock in `task2_regression/`.

## Exercise 6: Query plans and indexing

Report 3 (daily shipped units) was measured on 50,000 generated reservations, before and after the partial index `reservations_shipped_at_idx ON reservations (shipped_at) WHERE status = 'shipped'`. The scan changed from a sequential scan to an index scan, and execution time went from 23.9 ms to 17.9 ms with the same 1,382 rows. Full plans: `perf_before.txt`, `perf_after.txt`. Explanation: `PERFORMANCE.md`.

## Exercise 7: Review and debug

1. **AI review** (`task1_ai_review/`): the suggestion that two calls with the same `request_id` could hold stock twice was tested with two overlapping sessions in three scenarios. Stock was held once every time, so the suggestion was rejected. See `task1_ai_review/task1_result.md`.
2. **Regression test** (`task2_regression/`): the oversell race saved as session A and B scripts, with an automatic check of the expected final stock (on_hand 5, reserved 4, available 1). See `task2_regression/README.md`.

## Cleanup

`cleanup.sql` deletes the `T-...` test warehouses with their inventory and reservations, so the seed data and the Exercise 2 and 3 outputs stay unchanged.
