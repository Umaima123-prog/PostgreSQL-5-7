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

\echo
\echo === Check 3a: 10 on hand, reserve 3, then cancel ===
\echo --- reserve 3 (expect reserved 3, available 7)
SELECT * FROM reserve_stock('t-cancel-1', :w_cancel,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 3)));
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Cancel';
\echo --- cancel (expect on_hand 10, reserved 0, available 10)
SELECT cancel_reservation('t-cancel-1');
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Cancel';

\echo
\echo === Check 3b: 10 on hand, reserve 3, then ship ===
SELECT * FROM reserve_stock('t-ship-1', :w_ship,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 3)));
\echo --- ship (expect on_hand 7, reserved 0, available 7)
SELECT ship_reservation('t-ship-1');
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Ship';

\echo
\echo === Check 4a: one insufficient line rolls back the whole reservation ===
\echo --- SKU-001 x 3 is fine, SKU-002 x 5 is too much (only 2). EXPECTED ERROR
SELECT * FROM reserve_stock('t-rb-1', :w_rollback, jsonb_build_array(
  jsonb_build_object('product_id', :p1, 'quantity', 3),
  jsonb_build_object('product_id', :p2, 'quantity', 5)));
\echo --- T-Rollback must be unchanged (SKU-001 10/0/10, SKU-002 2/0/2)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Rollback' ORDER BY sku;
\echo --- no reservation row may exist for t-rb-1 (expect 0)
SELECT count(*) AS reservations_for_t_rb_1 FROM reservations WHERE request_id = 't-rb-1';
\echo --- the other warehouse stock is unchanged (SKU-001 10/0/10, SKU-002 2/0/2)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Other' ORDER BY sku;

\echo
\echo === Check 4b: retry with the same request id and payload ===
SELECT * FROM reserve_stock('t-retry-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4)));
\echo --- retry: same reservation id, replayed = t
SELECT * FROM reserve_stock('t-retry-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 4)));
\echo --- stock must be held only once (reserved 4, available 6)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Retry';

\echo
\echo === Check 4c: same request id, different payload. EXPECTED ERROR ===
SELECT * FROM reserve_stock('t-retry-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 3)));
\echo --- stock still unchanged (reserved 4, available 6)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-Retry';

\echo
\echo === Check 4d: ship or cancel again after cancellation or shipment ===
\echo --- ship a cancelled reservation. EXPECTED ERROR
SELECT ship_reservation('t-cancel-1');
\echo --- cancel it a second time. EXPECTED ERROR
SELECT cancel_reservation('t-cancel-1');
\echo --- ship an already shipped reservation. EXPECTED ERROR
SELECT ship_reservation('t-ship-1');
\echo --- stock did not change twice (T-Cancel 10/0/10, T-Ship 7/0/7)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse IN ('T-Cancel', 'T-Ship') ORDER BY warehouse;

\echo
\echo === Extra: input validation. All three are EXPECTED ERRORS ===
SELECT * FROM reserve_stock('t-bad-1', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p1, 'quantity', 0)));
SELECT * FROM reserve_stock('t-bad-2', :w_retry, jsonb_build_array(
  jsonb_build_object('product_id', :p1, 'quantity', 1),
  jsonb_build_object('product_id', :p1, 'quantity', 2)));
SELECT * FROM reserve_stock('t-bad-3', :w_retry,
  jsonb_build_array(jsonb_build_object('product_id', :p2, 'quantity', 1)));

\echo
\echo === Final state of all test warehouses ===
SELECT * FROM stock_by_warehouse_sku WHERE warehouse LIKE 'T-%' ORDER BY warehouse, sku;
SELECT request_id, status, shipped_at IS NOT NULL AS has_shipped_at, cancelled_at IS NOT NULL AS has_cancelled_at
FROM reservations ORDER BY id;