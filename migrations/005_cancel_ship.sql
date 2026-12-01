CREATE OR REPLACE VIEW stock_by_warehouse_sku AS
SELECT w.name AS warehouse, p.sku, i.on_hand, i.reserved, i.available
FROM inventory i
JOIN warehouses w ON w.id = i.warehouse_id
JOIN products p ON p.id = i.product_id;

CREATE OR REPLACE FUNCTION cancel_reservation(p_request_id text)
RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
  v_res  reservations%ROWTYPE;
  v_line record;
BEGIN
  SELECT * INTO v_res FROM reservations WHERE request_id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'reservation % not found', p_request_id;
  END IF;
  IF v_res.status <> 'pending' THEN
    RAISE EXCEPTION 'reservation % is % and cannot be cancelled', p_request_id, v_res.status;
  END IF;

  FOR v_line IN
    SELECT l.product_id, l.quantity
    FROM reservation_lines l
    WHERE l.reservation_id = v_res.id
    ORDER BY l.product_id
  LOOP
    UPDATE inventory i
    SET reserved = i.reserved - v_line.quantity
    WHERE i.warehouse_id = v_res.warehouse_id AND i.product_id = v_line.product_id;
  END LOOP;

  UPDATE reservations SET status = 'cancelled', cancelled_at = now() WHERE id = v_res.id;
  RETURN 'cancelled';
END;
$$;

CREATE OR REPLACE FUNCTION ship_reservation(p_request_id text)
RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
  v_res  reservations%ROWTYPE;
  v_line record;
BEGIN
  SELECT * INTO v_res FROM reservations WHERE request_id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'reservation % not found', p_request_id;
  END IF;
  IF v_res.status <> 'pending' THEN
    RAISE EXCEPTION 'reservation % is % and cannot be shipped', p_request_id, v_res.status;
  END IF;

  FOR v_line IN
    SELECT l.product_id, l.quantity
    FROM reservation_lines l
    WHERE l.reservation_id = v_res.id
    ORDER BY l.product_id
  LOOP
    UPDATE inventory i
    SET on_hand  = i.on_hand  - v_line.quantity,
        reserved = i.reserved - v_line.quantity
    WHERE i.warehouse_id = v_res.warehouse_id AND i.product_id = v_line.product_id;
  END LOOP;

  UPDATE reservations SET status = 'shipped', shipped_at = now() WHERE id = v_res.id;
  RETURN 'shipped';
END;
$$;