-- Verify the final state after both sessions have finished.
\pset pager off

\echo --- reservations in T-AIReview (a double hold would show 2 rows)
SELECT r.id, r.request_id, r.status, count(l.*) AS lines, coalesce(sum(l.quantity), 0) AS units
FROM reservations r
JOIN warehouses w ON w.id = r.warehouse_id
LEFT JOIN reservation_lines l ON l.reservation_id = r.id
WHERE w.name = 'T-AIReview'
GROUP BY r.id, r.request_id, r.status
ORDER BY r.id;

\echo --- stock (a double hold would show reserved 8)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-AIReview';

\echo --- consistency: inventory.reserved must equal the sum of pending lines
SELECT i.reserved AS inventory_reserved,
       (SELECT coalesce(sum(l.quantity), 0)
          FROM reservation_lines l JOIN reservations r ON r.id = l.reservation_id
         WHERE r.status = 'pending' AND l.warehouse_id = i.warehouse_id
           AND l.product_id = i.product_id) AS pending_line_units
FROM inventory i JOIN warehouses w ON w.id = i.warehouse_id
WHERE w.name = 'T-AIReview';
