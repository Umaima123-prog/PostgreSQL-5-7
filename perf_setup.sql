\pset pager off

-- same input always gives the same number between 0 and 1, so the data is repeatable
CREATE OR REPLACE FUNCTION perf_rand(i integer, salt text)
RETURNS double precision
LANGUAGE sql IMMUTABLE AS $$
  SELECT (('x' || substr(md5(i::text || salt), 1, 8))::bit(32)::bigint / 4294967296.0)::double precision
$$;

-- remove any earlier performance data
DELETE FROM reservation_lines WHERE reservation_id IN (SELECT id FROM reservations WHERE request_id LIKE 'perf-%');
DELETE FROM reservations WHERE request_id LIKE 'perf-%';
DELETE FROM inventory WHERE warehouse_id IN (SELECT id FROM warehouses WHERE name LIKE 'P-%');
DELETE FROM warehouses WHERE name LIKE 'P-%';

-- five performance warehouses with plenty of stock
INSERT INTO warehouses (name, location) VALUES
 ('P-Lahore', 'perf'), ('P-Karachi', 'perf'), ('P-Islamabad', 'perf'),
 ('P-Multan', 'perf'), ('P-Peshawar', 'perf');

INSERT INTO inventory (warehouse_id, product_id, on_hand, reserved)
SELECT w.id, p.id, 1000000, 0
FROM warehouses w CROSS JOIN products p
WHERE w.name LIKE 'P-%';

-- 50,000 reservations over 180 days, created in time order
INSERT INTO reservations (request_id, warehouse_id, status, payload_hash, created_at, shipped_at, cancelled_at)
SELECT 'perf-' || lpad(t.i::text, 6, '0'),
       ws.ids[1 + floor(t.r_wh * cardinality(ws.ids))::int],
       t.status,
       md5('perf-' || t.i),
       t.created_at,
       CASE WHEN t.status = 'shipped' THEN
         date_trunc('second', LEAST(t.created_at + t.r_lag * interval '72 hours', timestamptz '2026-12-01 00:00:00+05')) END,
       CASE WHEN t.status = 'cancelled' THEN
         date_trunc('second', LEAST(t.created_at + t.r_lag * interval '72 hours', timestamptz '2026-12-01 00:00:00+05')) END
FROM (
  SELECT g.i,
         perf_rand(g.i, 'wh')  AS r_wh,
         perf_rand(g.i, 'lag') AS r_lag,
         date_trunc('second',
           timestamptz '2026-12-01 00:00:00+05' - interval '180 days'
           + (g.i - 1 + perf_rand(g.i, 'ts')) * (interval '180 days' / 50000)) AS created_at,
         CASE
           WHEN g.i > 49000 THEN
             CASE WHEN perf_rand(g.i, 'st') < 0.60 THEN 'pending'
                  WHEN perf_rand(g.i, 'st') < 0.90 THEN 'shipped'
                  ELSE 'cancelled' END
           ELSE
             CASE WHEN perf_rand(g.i, 'st') < 0.72 THEN 'shipped'
                  WHEN perf_rand(g.i, 'st') < 0.96 THEN 'cancelled'
                  ELSE 'pending' END
         END AS status
  FROM generate_series(1, 50000) AS g(i)
) t
CROSS JOIN (SELECT array_agg(id ORDER BY name) AS ids FROM warehouses WHERE name LIKE 'P-%') ws
ORDER BY t.i;

-- 1 to 3 lines per reservation, distinct products
WITH prod AS (SELECT array_agg(id ORDER BY id) AS ids FROM products),
perf AS (
  SELECT r.id AS reservation_id, r.warehouse_id, substr(r.request_id, 6)::int AS i
  FROM reservations r
  WHERE r.request_id LIKE 'perf-%'
)
INSERT INTO reservation_lines (reservation_id, warehouse_id, product_id, quantity)
SELECT p.reservation_id, p.warehouse_id,
       prod.ids[1 + ((floor(perf_rand(p.i, 'base') * cardinality(prod.ids))::int + j - 1) % cardinality(prod.ids))],
       1 + floor(perf_rand(p.i, 'q' || j) * 5)::int
FROM perf p
CROSS JOIN prod
CROSS JOIN LATERAL generate_series(1, 1 + floor(perf_rand(p.i, 'k') * 3)::int) AS j
ORDER BY p.reservation_id, j;

-- keep inventory consistent with the pending lines
UPDATE inventory i SET reserved = s.q
FROM (
  SELECT l.warehouse_id, l.product_id, sum(l.quantity) AS q
  FROM reservation_lines l
  JOIN reservations r ON r.id = l.reservation_id
  WHERE r.status = 'pending' AND r.request_id LIKE 'perf-%'
  GROUP BY 1, 2
) s
WHERE i.warehouse_id = s.warehouse_id AND i.product_id = s.product_id;

-- refresh the planner statistics
VACUUM (ANALYZE) reservations;
VACUUM (ANALYZE) reservation_lines;
VACUUM (ANALYZE) inventory;

-- sanity checks
SELECT status, count(*) AS rows, min(created_at)::date AS first_day, max(created_at)::date AS last_day
FROM reservations WHERE request_id LIKE 'perf-%' GROUP BY status ORDER BY status;
SELECT count(*) AS perf_reservations FROM reservations WHERE request_id LIKE 'perf-%';
SELECT count(*) AS perf_lines FROM reservation_lines l JOIN reservations r ON r.id = l.reservation_id WHERE r.request_id LIKE 'perf-%';