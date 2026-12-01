-- Session A: reserves 4 x SKU-001 under request id :req, then keeps the
-- transaction OPEN for 6 seconds before running :action (COMMIT or ROLLBACK).
-- This forces the worst case for the race: A's reservation row exists but is
-- not committed when session B arrives with the same request id.
--
-- Manual use (window 1):
--   psql -p 5433 -U postgres -d warehouse_training -v req=t-ai-commit -v action=COMMIT -f task1_session_a.sql
\set ON_ERROR_STOP on
\pset pager off

SELECT id AS wh FROM warehouses WHERE name = 'T-AIReview' \gset
SELECT id AS p1 FROM products   WHERE sku  = 'SKU-001'    \gset

BEGIN;
SELECT 'A' AS session, clock_timestamp()::time(3) AS reserve_called;
SELECT * FROM reserve_stock(:'req', :wh,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4)));
\echo A: reservation row inserted but NOT committed, holding the transaction for 6 s
SELECT pg_sleep(6);
SELECT 'A' AS session, clock_timestamp()::time(3) AS ending_with, :'action' AS action;
:action ;
