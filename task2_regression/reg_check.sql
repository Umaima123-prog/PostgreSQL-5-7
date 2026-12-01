-- Final check, run after both sessions have finished.
-- EXPECTED FINAL STOCK for T-RegRace / SKU-001:
--   on_hand 5, reserved 4, available 1
--   exactly one reservation: t-reg-a (pending, 4 units); no t-reg-b
--   inventory.reserved = sum of pending reservation lines
-- Prints PASS, or stops with an ERROR that names the mismatch.
\set ON_ERROR_STOP on
\pset pager off

\echo --- final stock (expected: on_hand 5, reserved 4, available 1)
SELECT * FROM stock_by_warehouse_sku WHERE warehouse = 'T-RegRace';

\echo --- reservations (expected: only t-reg-a, pending, 4 units)
SELECT r.request_id, r.status, coalesce(sum(l.quantity), 0) AS units
FROM reservations r
JOIN warehouses w ON w.id = r.warehouse_id
LEFT JOIN reservation_lines l ON l.reservation_id = r.id
WHERE w.name = 'T-RegRace'
GROUP BY r.request_id, r.status
ORDER BY r.request_id;

DO $$
DECLARE
  v_on_hand  integer;
  v_reserved integer;
  v_avail    integer;
  v_list     text;
  v_lines    integer;
BEGIN
  SELECT on_hand, reserved, available INTO v_on_hand, v_reserved, v_avail
  FROM stock_by_warehouse_sku WHERE warehouse = 'T-RegRace' AND sku = 'SKU-001';

  IF v_on_hand IS DISTINCT FROM 5 OR v_reserved IS DISTINCT FROM 4 OR v_avail IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'FAIL: expected stock 5/4/1 (on_hand/reserved/available), got %/%/%',
      v_on_hand, v_reserved, v_avail;
  END IF;

  SELECT string_agg(r.request_id || ':' || r.status, ', ' ORDER BY r.request_id) INTO v_list
  FROM reservations r JOIN warehouses w ON w.id = r.warehouse_id
  WHERE w.name = 'T-RegRace';

  IF v_list IS DISTINCT FROM 't-reg-a:pending' THEN
    RAISE EXCEPTION 'FAIL: expected only reservation t-reg-a:pending, got %', coalesce(v_list, 'none');
  END IF;

  SELECT coalesce(sum(l.quantity), 0) INTO v_lines
  FROM reservation_lines l
  JOIN reservations r ON r.id = l.reservation_id
  JOIN warehouses w ON w.id = l.warehouse_id
  WHERE w.name = 'T-RegRace' AND r.status = 'pending';

  IF v_lines <> v_reserved THEN
    RAISE EXCEPTION 'FAIL: inventory.reserved (%) does not match pending lines (%)', v_reserved, v_lines;
  END IF;

  RAISE NOTICE 'PASS: final stock on_hand 5, reserved 4, available 1; only t-reg-a exists';
END
$$;
