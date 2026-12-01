CREATE OR REPLACE FUNCTION reserve_stock(
  p_request_id   text,
  p_warehouse_id integer,
  p_lines        jsonb
) RETURNS TABLE (out_reservation_id integer, replayed boolean)
LANGUAGE plpgsql AS $$
DECLARE
  v_hash          text;
  v_id            integer;
  v_existing_hash text;
  v_line          record;
  v_available     integer;
BEGIN
  IF p_request_id IS NULL OR btrim(p_request_id) = '' THEN
    RAISE EXCEPTION 'request_id is required';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'at least one line is required';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_lines) AS l(product_id integer, quantity integer)
             WHERE l.product_id IS NULL OR l.quantity IS NULL OR l.quantity <= 0) THEN
    RAISE EXCEPTION 'every line needs a product_id and a positive quantity';
  END IF;
  IF (SELECT count(*) <> count(DISTINCT l.product_id)
      FROM jsonb_to_recordset(p_lines) AS l(product_id integer, quantity integer)) THEN
    RAISE EXCEPTION 'a product can appear only once per reservation';
  END IF;

  -- fingerprint of the request: warehouse + sorted (product, quantity) pairs
  SELECT md5(p_warehouse_id::text || '|' ||
             string_agg(l.product_id::text || ':' || l.quantity::text, ',' ORDER BY l.product_id))
  INTO v_hash
  FROM jsonb_to_recordset(p_lines) AS l(product_id integer, quantity integer);

  INSERT INTO reservations (request_id, warehouse_id, payload_hash)
  VALUES (p_request_id, p_warehouse_id, v_hash)
  ON CONFLICT (request_id) DO NOTHING
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    -- this request_id was already used: replay or reject
    SELECT r.id, r.payload_hash INTO v_id, v_existing_hash
    FROM reservations r WHERE r.request_id = p_request_id;
    IF v_existing_hash <> v_hash THEN
      RAISE EXCEPTION 'request_id % was already used with a different payload', p_request_id;
    END IF;
    RETURN QUERY SELECT v_id, true;
    RETURN;
  END IF;

  -- lock and hold each line, always in ascending product_id order
  FOR v_line IN
    SELECT l.product_id, l.quantity
    FROM jsonb_to_recordset(p_lines) AS l(product_id integer, quantity integer)
    ORDER BY l.product_id
  LOOP
    SELECT i.available INTO v_available
    FROM inventory i
    WHERE i.warehouse_id = p_warehouse_id AND i.product_id = v_line.product_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'product % is not stocked in warehouse %', v_line.product_id, p_warehouse_id;
    END IF;
    IF v_available < v_line.quantity THEN
      RAISE EXCEPTION 'insufficient stock for product %: requested %, available %',
        v_line.product_id, v_line.quantity, v_available;
    END IF;

    UPDATE inventory i SET reserved = i.reserved + v_line.quantity
    WHERE i.warehouse_id = p_warehouse_id AND i.product_id = v_line.product_id;

    INSERT INTO reservation_lines (reservation_id, warehouse_id, product_id, quantity)
    VALUES (v_id, p_warehouse_id, v_line.product_id, v_line.quantity);
  END LOOP;

  RETURN QUERY SELECT v_id, false;
END;
$$;