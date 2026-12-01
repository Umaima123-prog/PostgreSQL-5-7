\pset pager off
\set from_date '2026-11-10'
\set to_date '2026-11-16'

EXPLAIN (ANALYZE, BUFFERS)
SELECT (r.shipped_at AT TIME ZONE 'Asia/Karachi')::date AS ship_date,
       w.name AS warehouse,
       p.sku,
       sum(l.quantity) AS units_shipped
FROM reservations r
JOIN warehouses w ON w.id = r.warehouse_id
JOIN reservation_lines l ON l.reservation_id = r.id
JOIN products p ON p.id = l.product_id
WHERE r.status = 'shipped'
  AND r.shipped_at >= (:'from_date'::date)::timestamp AT TIME ZONE 'Asia/Karachi'
  AND r.shipped_at <  (:'to_date'::date + 1)::timestamp AT TIME ZONE 'Asia/Karachi'
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;