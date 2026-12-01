-- Session B: while A still holds its lock, asks for 4 units of the same product.
-- Expected: B waits for A, then FAILS with
--   insufficient stock for product <id>: requested 4, available 1
-- The DO block checks this by itself and prints PASS, or FAIL when
--   * B succeeds (stock oversold), or
--   * B fails with any other error (for example a CHECK violation, which
--     would mean the lock no longer protects the availability check).
--
--   psql -p 5433 -U postgres -d warehouse_training -f reg_session_b.sql
\set ON_ERROR_STOP on
\pset pager off

SET lock_timeout = '30s';
SELECT 'B' AS session, clock_timestamp()::time(3) AS reserve_called;

DO $$
DECLARE
  v_wh     integer;
  v_p1     integer;
  v_start  timestamptz := clock_timestamp();
  v_waited interval;
  v_expect text;
BEGIN
  SELECT id INTO v_wh FROM warehouses WHERE name = 'T-RegRace';
  SELECT id INTO v_p1 FROM products   WHERE sku  = 'SKU-001';
  v_expect := format('insufficient stock for product %s: requested 4, available 1', v_p1);

  BEGIN
    PERFORM reserve_stock('t-reg-b', v_wh,
      jsonb_build_array(jsonb_build_object('product_id', v_p1, 'quantity', 4)));
  EXCEPTION WHEN OTHERS THEN
    v_waited := clock_timestamp() - v_start;
    IF SQLERRM = v_expect THEN
      RAISE NOTICE 'PASS (session B): rejected after waiting % with: %', v_waited, SQLERRM;
      IF v_waited < interval '1 second' THEN
        RAISE WARNING 'B did not wait for A, so the sessions did not overlap. Start B while A is sleeping and run again.';
      END IF;
      RETURN;
    END IF;
    RAISE EXCEPTION 'FAIL (session B): expected "%", got "%"', v_expect, SQLERRM;
  END;

  -- reaching this line means the reservation succeeded: keep it so the
  -- final stock check also shows the oversell
  RAISE WARNING 'FAIL (session B): t-reg-b was reserved, stock was oversold';
END
$$;
