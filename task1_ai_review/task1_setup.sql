-- Task 1 setup: a fresh test warehouse T-AIReview with 10 x SKU-001.
-- Run before each scenario. Removed later by cleanup.sql (it deletes every T-% warehouse).
\set ON_ERROR_STOP on
\pset pager off

DELETE FROM reservation_lines WHERE reservation_id IN (
  SELECT r.id FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
  WHERE w.name = 'T-AIReview');
DELETE FROM reservations WHERE warehouse_id IN (SELECT id FROM warehouses WHERE name = 'T-AIReview');
DELETE FROM inventory    WHERE warehouse_id IN (SELECT id FROM warehouses WHERE name = 'T-AIReview');
DELETE FROM warehouses   WHERE name = 'T-AIReview';

INSERT INTO warehouses (name, location) VALUES ('T-AIReview', 'test');

INSERT INTO inventory (warehouse_id, product_id, on_hand, reserved)
SELECT w.id, p.id, 10, 0
FROM warehouses w, products p
WHERE w.name = 'T-AIReview' AND p.sku = 'SKU-001';

\echo --- starting state (expect on_hand 10, reserved 0, available 10)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-AIReview';
