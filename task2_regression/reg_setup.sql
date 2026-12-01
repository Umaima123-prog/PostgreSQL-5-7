-- Regression test setup: oversell race.
-- Fresh test warehouse T-RegRace with on_hand 5, reserved 0 for SKU-001.
-- Removed later by cleanup.sql (it deletes every T-% warehouse).
\set ON_ERROR_STOP on
\pset pager off

DELETE FROM reservation_lines WHERE reservation_id IN (
  SELECT r.id FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
  WHERE w.name = 'T-RegRace');
DELETE FROM reservations WHERE warehouse_id IN (SELECT id FROM warehouses WHERE name = 'T-RegRace');
DELETE FROM inventory    WHERE warehouse_id IN (SELECT id FROM warehouses WHERE name = 'T-RegRace');
DELETE FROM warehouses   WHERE name = 'T-RegRace';

INSERT INTO warehouses (name, location) VALUES ('T-RegRace', 'test');

INSERT INTO inventory (warehouse_id, product_id, on_hand, reserved)
SELECT w.id, p.id, 5, 0
FROM warehouses w, products p
WHERE w.name = 'T-RegRace' AND p.sku = 'SKU-001';

\echo --- starting stock (on_hand 5, reserved 0, available 5)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-RegRace';
