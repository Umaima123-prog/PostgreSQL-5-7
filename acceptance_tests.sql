-- Exercise 5 acceptance checks. Every check is an assertion: if a result is
-- wrong, psql stops with "ERROR: FAIL [...]" naming the check and exits with
-- a non-zero code. "ALL ACCEPTANCE CHECKS PASSED" is printed only at the end.
-- Calls that must fail go through pg_temp.expect_error, which fails the check
-- if the call succeeds or fails with a different message.
\set ON_ERROR_STOP on
\pset pager off

\echo === Cleanup of old test data ===
DELETE FROM reservation_lines WHERE reservation_id IN (
  SELECT r.id FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
  WHERE w.name LIKE 'T-%' OR w.name = 'Test Warehouse');
DELETE FROM reservations WHERE warehouse_id IN (
  SELECT id FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse');
DELETE FROM inventory WHERE warehouse_id IN (
  SELECT id FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse');
DELETE FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse';

\echo === Setup: six test warehouses ===
INSERT INTO warehouses (name, location) VALUES
 ('T-Race', 'test'), ('T-Cancel', 'test'), ('T-Ship', 'test'),
 ('T-Retry', 'test'), ('T-Rollback', 'test'), ('T-Other', 'test');

INSERT INTO inventory (warehouse_id, product_id, on_hand, reserved)
SELECT w.id, p.id, v.on_hand, 0
FROM (VALUES
  ('T-Race',     'SKU-001', 5),
  ('T-Cancel',   'SKU-001', 10),
  ('T-Ship',     'SKU-001', 10),
  ('T-Retry',    'SKU-001', 10),
  ('T-Rollback', 'SKU-001', 10), ('T-Rollback', 'SKU-002', 2),
  ('T-Other',    'SKU-001', 10), ('T-Other',    'SKU-002', 2)
) AS v(wh, sku, on_hand)
JOIN warehouses w ON w.name = v.wh
JOIN products p ON p.sku = v.sku;

SELECT (SELECT id FROM warehouses WHERE name = 'T-Race')     AS w_race,
       (SELECT id FROM warehouses WHERE name = 'T-Cancel')   AS w_cancel,
       (SELECT id FROM warehouses WHERE name = 'T-Ship')     AS w_ship,
       (SELECT id FROM warehouses WHERE name = 'T-Retry')    AS w_retry,
       (SELECT id FROM warehouses WHERE name = 'T-Rollback') AS w_rollback,
       (SELECT id FROM products WHERE sku = 'SKU-001')       AS p1,
       (SELECT id FROM products WHERE sku = 'SKU-002')       AS p2
\gset

\echo === Assertion helpers (session-local, in pg_temp) ===
CREATE FUNCTION pg_temp.assert_stock(p_label text, p_wh text, p_sku text,
                                     p_on_hand int, p_reserved int, p_available int)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE s record;
BEGIN
  SELECT on_hand, reserved, available INTO s
  FROM stock_by_warehouse_sku WHERE warehouse = p_wh AND sku = p_sku;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'FAIL [%]: no stock row for % / %', p_label, p_wh, p_sku;
  END IF;
  IF s.on_hand IS DISTINCT FROM p_on_hand OR s.reserved IS DISTINCT FROM p_reserved
     OR s.available IS DISTINCT FROM p_available THEN
    RAISE EXCEPTION 'FAIL [%]: % / % expected %/%/% (on_hand/reserved/available), got %/%/%',
      p_label, p_wh, p_sku, p_on_hand, p_reserved, p_available, s.on_hand, s.reserved, s.available;
  END IF;
  RAISE NOTICE 'PASS [%]: % / % = %/%/%', p_label, p_wh, p_sku, p_on_hand, p_reserved, p_available;
END $$;

CREATE FUNCTION pg_temp.expect_error(p_label text, p_sql text, p_pattern text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_msg text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    v_msg := SQLERRM;
  END;
  IF v_msg IS NULL THEN
    RAISE EXCEPTION 'FAIL [%]: expected an error like "%", but the call succeeded', p_label, p_pattern;
  END IF;
  IF v_msg NOT LIKE p_pattern THEN
    RAISE EXCEPTION 'FAIL [%]: expected an error like "%", got "%"', p_label, p_pattern, v_msg;
  END IF;
  RAISE NOTICE 'PASS [%]: rejected with "%"', p_label, v_msg;
END $$;

CREATE FUNCTION pg_temp.assert_eq(p_label text, p_actual anycompatible, p_expected anycompatible)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_actual IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION 'FAIL [%]: expected %, got %', p_label, p_expected, p_actual;
  END IF;
  RAISE NOTICE 'PASS [%]: %', p_label, p_actual;
END $$;

\echo
\echo === Check 3a: 10 on hand, reserve 3, then cancel ===
SELECT replayed AS cancel_replayed
FROM reserve_stock('t-cancel-1', :w_cancel,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 3))) \gset
SELECT pg_temp.assert_eq('3a new reservation is not a replay', :'cancel_replayed'::boolean, false);
SELECT pg_temp.assert_stock('3a after reserve', 'T-Cancel', 'SKU-001', 10, 3, 7);
SELECT cancel_reservation('t-cancel-1');
SELECT pg_temp.assert_stock('3a after cancel', 'T-Cancel', 'SKU-001', 10, 0, 10);
SELECT pg_temp.assert_eq('3a status after cancel',
  (SELECT status || '/' || (cancelled_at IS NOT NULL) FROM reservations WHERE request_id = 't-cancel-1'),
  'cancelled/true');

\echo
\echo === Check 3b: 10 on hand, reserve 3, then ship ===
SELECT * FROM reserve_stock('t-ship-1', :w_ship,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 3)));
SELECT pg_temp.assert_stock('3b after reserve', 'T-Ship', 'SKU-001', 10, 3, 7);
SELECT ship_reservation('t-ship-1');
SELECT pg_temp.assert_stock('3b after ship', 'T-Ship', 'SKU-001', 7, 0, 7);
SELECT pg_temp.assert_eq('3b status after ship',
  (SELECT status || '/' || (shipped_at IS NOT NULL) FROM reservations WHERE request_id = 't-ship-1'),
  'shipped/true');

\echo
\echo === Check 4a: one insufficient line rolls back the whole reservation ===
\echo --- SKU-001 x 3 is fine, SKU-002 x 5 is too much (only 2)
SELECT pg_temp.expect_error('4a insufficient line rejected',
  format($q$SELECT * FROM reserve_stock('t-rb-1', %s, jsonb_build_array(
    jsonb_build_object('product_id', %s, 'quantity', 3),
    jsonb_build_object('product_id', %s, 'quantity', 5)))$q$, :w_rollback, :p1, :p2),
  'insufficient stock for product %: requested 5, available 2');
SELECT pg_temp.assert_stock('4a T-Rollback SKU-001 unchanged', 'T-Rollback', 'SKU-001', 10, 0, 10);
SELECT pg_temp.assert_stock('4a T-Rollback SKU-002 unchanged', 'T-Rollback', 'SKU-002', 2, 0, 2);
SELECT pg_temp.assert_eq('4a no reservation row for t-rb-1',
  (SELECT count(*) FROM reservations WHERE request_id = 't-rb-1'), 0::bigint);
SELECT pg_temp.assert_stock('4a T-Other SKU-001 unchanged', 'T-Other', 'SKU-001', 10, 0, 10);
SELECT pg_temp.assert_stock('4a T-Other SKU-002 unchanged', 'T-Other', 'SKU-002', 2, 0, 2);

\echo
\echo === Check 4b: retry with the same request id and payload ===
SELECT out_reservation_id AS retry_id_1, replayed AS retry_replayed_1
FROM reserve_stock('t-retry-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4))) \gset
SELECT out_reservation_id AS retry_id_2, replayed AS retry_replayed_2
FROM reserve_stock('t-retry-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4))) \gset
SELECT pg_temp.assert_eq('4b first call is not a replay', :'retry_replayed_1'::boolean, false);
SELECT pg_temp.assert_eq('4b retry is a replay', :'retry_replayed_2'::boolean, true);
SELECT pg_temp.assert_eq('4b retry returns the same reservation id', :retry_id_2, :retry_id_1);
SELECT pg_temp.assert_eq('4b exactly one reservation row for t-retry-1',
  (SELECT count(*) FROM reservations WHERE request_id = 't-retry-1'), 1::bigint);
SELECT pg_temp.assert_stock('4b stock held once', 'T-Retry', 'SKU-001', 10, 4, 6);

\echo
\echo === Check 4c: same request id, different payload ===
SELECT pg_temp.expect_error('4c different payload rejected',
  format($q$SELECT * FROM reserve_stock('t-retry-1', %s,
    jsonb_build_array(jsonb_build_object('product_id', %s, 'quantity', 3)))$q$, :w_retry, :p1),
  'request_id t-retry-1 was already used with a different payload');
SELECT pg_temp.assert_stock('4c stock unchanged', 'T-Retry', 'SKU-001', 10, 4, 6);

\echo
\echo === Check 4d: ship or cancel again after cancellation or shipment ===
SELECT pg_temp.expect_error('4d ship a cancelled reservation',
  $q$SELECT ship_reservation('t-cancel-1')$q$,
  'reservation t-cancel-1 is cancelled and cannot be shipped');
SELECT pg_temp.expect_error('4d cancel twice',
  $q$SELECT cancel_reservation('t-cancel-1')$q$,
  'reservation t-cancel-1 is cancelled and cannot be cancelled');
SELECT pg_temp.expect_error('4d ship twice',
  $q$SELECT ship_reservation('t-ship-1')$q$,
  'reservation t-ship-1 is shipped and cannot be shipped');
SELECT pg_temp.assert_stock('4d T-Cancel unchanged', 'T-Cancel', 'SKU-001', 10, 0, 10);
SELECT pg_temp.assert_stock('4d T-Ship unchanged', 'T-Ship', 'SKU-001', 7, 0, 7);

\echo
\echo === Extra: input validation ===
SELECT pg_temp.expect_error('extra zero quantity',
  format($q$SELECT * FROM reserve_stock('t-bad-1', %s,
    jsonb_build_array(jsonb_build_object('product_id', %s, 'quantity', 0)))$q$, :w_retry, :p1),
  'every line needs a product_id and a positive quantity');
SELECT pg_temp.expect_error('extra duplicate product',
  format($q$SELECT * FROM reserve_stock('t-bad-2', %s, jsonb_build_array(
    jsonb_build_object('product_id', %s, 'quantity', 1),
    jsonb_build_object('product_id', %s, 'quantity', 2)))$q$, :w_retry, :p1, :p1),
  'a product can appear only once per reservation');
SELECT pg_temp.expect_error('extra product not stocked in warehouse',
  format($q$SELECT * FROM reserve_stock('t-bad-3', %s,
    jsonb_build_array(jsonb_build_object('product_id', %s, 'quantity', 1)))$q$, :w_retry, :p2),
  'product % is not stocked in warehouse %');
SELECT pg_temp.assert_eq('extra no rows for rejected requests',
  (SELECT count(*) FROM reservations WHERE request_id LIKE 't-bad-%'), 0::bigint);
SELECT pg_temp.assert_stock('extra T-Retry unchanged', 'T-Retry', 'SKU-001', 10, 4, 6);

\echo
\echo === Invariant: inventory.reserved equals the pending lines in every test warehouse ===
SELECT pg_temp.assert_eq('rows where reserved <> pending lines',
  (SELECT count(*) FROM inventory i JOIN warehouses w ON w.id = i.warehouse_id
   WHERE w.name LIKE 'T-%'
     AND i.reserved <> (SELECT coalesce(sum(l.quantity), 0)
                        FROM reservation_lines l JOIN reservations r ON r.id = l.reservation_id
                        WHERE l.warehouse_id = i.warehouse_id AND l.product_id = i.product_id
                          AND r.status = 'pending')),
  0::bigint);

\echo
\echo === Final state of all test warehouses ===
SELECT * FROM stock_by_warehouse_sku WHERE warehouse LIKE 'T-%' ORDER BY warehouse, sku;
SELECT r.request_id, r.status, r.shipped_at IS NOT NULL AS has_shipped_at,
       r.cancelled_at IS NOT NULL AS has_cancelled_at
FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
WHERE w.name LIKE 'T-%' ORDER BY r.id;

\echo
\echo ALL ACCEPTANCE CHECKS PASSED
