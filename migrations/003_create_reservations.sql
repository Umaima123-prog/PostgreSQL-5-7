CREATE TABLE reservations (
  id            integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  request_id    text NOT NULL UNIQUE,
  warehouse_id  integer NOT NULL REFERENCES warehouses(id),
  status        text NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending', 'shipped', 'cancelled')),
  payload_hash  text NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  shipped_at    timestamptz,
  cancelled_at  timestamptz,
  UNIQUE (id, warehouse_id),
  CONSTRAINT status_timestamps CHECK (
    (status = 'pending'   AND shipped_at IS NULL     AND cancelled_at IS NULL) OR
    (status = 'shipped'   AND shipped_at IS NOT NULL AND cancelled_at IS NULL) OR
    (status = 'cancelled' AND cancelled_at IS NOT NULL AND shipped_at IS NULL)
  )
);

CREATE TABLE reservation_lines (
  reservation_id  integer NOT NULL,
  warehouse_id    integer NOT NULL,
  product_id      integer NOT NULL,
  quantity        integer NOT NULL CHECK (quantity > 0),
  PRIMARY KEY (reservation_id, product_id),
  FOREIGN KEY (reservation_id, warehouse_id)
    REFERENCES reservations (id, warehouse_id),
  FOREIGN KEY (warehouse_id, product_id)
    REFERENCES inventory (warehouse_id, product_id)
);

CREATE INDEX reservations_pending_idx
  ON reservations (created_at) WHERE status = 'pending';