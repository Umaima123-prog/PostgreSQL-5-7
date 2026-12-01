-- Seed data from Exercises 1-4 (no-AI work, original repo: PostgreSQL-1-4), copied unchanged.
-- Run once, after setup/001_002_base_schema.sql.
--
-- What the data covers (Exercise 2 and 3 requirements):
--   * two warehouses with overlapping products (SKU-001, SKU-002 in Lahore Main and Karachi Hub)
--   * a zero-stock item (SKU-003 in Lahore Main)
--   * products with no inventory row (SKU-006, SKU-007)
--   * an empty warehouse (Islamabad Depot) for the Exercise 3 summary

INSERT INTO products (sku, name, unit_price) VALUES
 ('SKU-001', 'Pallet Jack', 450.00),
 ('SKU-002', 'Barcode Scanner', 120.50),
 ('SKU-003', 'Shelf Bracket', 15.99),
 ('SKU-004', 'Packing Tape', 3.25),
 ('SKU-005', 'Forklift Battery', 980.00),
 ('SKU-006', 'Safety Vest', 12.75),
 ('SKU-007', 'Label Printer', 210.00),
 ('SKU-008', 'Cardboard Box', 1.10);

INSERT INTO warehouses (name, location) VALUES
 ('Lahore Main', 'Lahore'),
 ('Karachi Hub', 'Karachi'),
 ('Islamabad Depot', 'Islamabad');

INSERT INTO inventory (warehouse_id, product_id, on_hand, reserved)
SELECT w.id, p.id, v.on_hand, v.reserved
FROM (VALUES
  ('Lahore Main', 'SKU-001', 50, 10),
  ('Lahore Main', 'SKU-002', 30, 5),
  ('Lahore Main', 'SKU-003', 0, 0),
  ('Lahore Main', 'SKU-004', 200, 40),
  ('Karachi Hub', 'SKU-001', 20, 20),
  ('Karachi Hub', 'SKU-002', 15, 0),
  ('Karachi Hub', 'SKU-005', 8, 2)
) AS v(wh, sku, on_hand, reserved)
JOIN warehouses w ON w.name = v.wh
JOIN products p ON p.sku = v.sku;

-- Exercise 1 changes, so the data matches the Exercise 3 sample outputs:
-- SKU-004 was updated to 5.00 and SKU-008 was deleted.
UPDATE products SET unit_price = 5.00 WHERE sku = 'SKU-004';
DELETE FROM products WHERE sku = 'SKU-008';
