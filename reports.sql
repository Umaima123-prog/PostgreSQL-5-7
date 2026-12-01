\pset pager off

\if :{?cutoff}
\else
  SELECT now() AS cutoff \gset
\endif

\if :{?from_date}
\else
  SELECT ((now() AT TIME ZONE 'Asia/Karachi')::date - 7) AS from_date,
         (now() AT TIME ZONE 'Asia/Karachi')::date AS to_date \gset
\endif

\echo === Report 1: available stock by warehouse and SKU ===
SELECT warehouse, sku, on_hand, reserved, available
FROM stock_by_warehouse_sku
ORDER BY warehouse, sku;

\echo === Report 2: pending reservations older than the cutoff ===
SELECT r.request_id, w.name AS warehouse, r.created_at, p.sku, l.quantity
FROM reservations r
JOIN warehouses w ON w.id = r.warehouse_id
JOIN reservation_lines l ON l.reservation_id = r.id
JOIN products p ON p.id = l.product_id
WHERE r.status = 'pending'
  AND r.created_at < :'cutoff'::timestamptz
ORDER BY r.created_at, r.request_id, p.sku;

\echo === Report 3: units shipped per day by warehouse and SKU (Asia/Karachi days) ===
SELECT (r.shipped_at AT TIME ZONE 'Asia/Karachi')::date AS ship_date,
       w.name AS warehouse,
       p.sku,
       sum(l.quantity) AS units_shipped
FROM reservations r
JOIN warehouses w ON w.id = r.warehouse_id
JOIN reservation_lines l ON l.reservation_id = r.id
JOIN products p ON p.id = l.product_id
-- Half-open range on the raw shipped_at column so the planner can use
-- reservations_shipped_at_idx (partial index WHERE status = 'shipped').
-- from_date 00:00 to (to_date + 1) 00:00, both as Asia/Karachi local time,
-- covers the same Karachi calendar days as the old ::date BETWEEN filter.
WHERE r.status = 'shipped'
  AND r.shipped_at >= (:'from_date'::date)::timestamp AT TIME ZONE 'Asia/Karachi'
  AND r.shipped_at <  (:'to_date'::date + 1)::timestamp AT TIME ZONE 'Asia/Karachi'
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;