-- Session A: reserves 4 of the 5 units and keeps the transaction (and the
-- inventory row lock) open for 5 seconds before COMMIT. Start session B
-- during those 5 seconds.
--
--   psql -p 5433 -U postgres -d warehouse_training -f reg_session_a.sql
\set ON_ERROR_STOP on
\pset pager off

SELECT id AS wh FROM warehouses WHERE name = 'T-RegRace' \gset
SELECT id AS p1 FROM products   WHERE sku  = 'SKU-001'   \gset

BEGIN;
SELECT 'A' AS session, clock_timestamp()::time(3) AS reserve_called;
SELECT * FROM reserve_stock('t-reg-a', :wh,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4)));
\echo A: 4 units reserved, row lock held, committing in 5 s
SELECT pg_sleep(5);
SELECT 'A' AS session, clock_timestamp()::time(3) AS committing;
COMMIT;
