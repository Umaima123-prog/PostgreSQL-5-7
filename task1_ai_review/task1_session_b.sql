-- Session B: the "retry". It calls reserve_stock with the SAME request id
-- while session A's transaction is still open. :qty is 4 (same payload) or
-- 3 (different payload).
--
-- Manual use (window 2, start it while window 1 is sleeping):
--   psql -p 5433 -U postgres -d warehouse_training -v req=t-ai-commit -v qty=4 -f task1_session_b.sql
\pset pager off

SELECT id AS wh FROM warehouses WHERE name = 'T-AIReview' \gset
SELECT id AS p1 FROM products   WHERE sku  = 'SKU-001'    \gset

SET lock_timeout = '30s';
SELECT 'B' AS session, clock_timestamp()::time(3) AS reserve_called;
\timing on
SELECT * FROM reserve_stock(:'req', :wh,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', :qty)));
\timing off
SELECT 'B' AS session, clock_timestamp()::time(3) AS reserve_returned;
