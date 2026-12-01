DELETE FROM reservation_lines WHERE reservation_id IN (
  SELECT r.id FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
  WHERE w.name LIKE 'T-%' OR w.name = 'Test Warehouse');
DELETE FROM reservations WHERE warehouse_id IN (
  SELECT id FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse');
DELETE FROM inventory WHERE warehouse_id IN (
  SELECT id FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse');
DELETE FROM warehouses WHERE name LIKE 'T-%' OR name = 'Test Warehouse';

SELECT name FROM warehouses ORDER BY name;