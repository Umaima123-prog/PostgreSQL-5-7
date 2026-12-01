CREATE INDEX reservations_shipped_at_idx
  ON reservations (shipped_at)
  WHERE status = 'shipped';