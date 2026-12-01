-- Base schema from Exercises 1-4 (no-AI work, original repo: PostgreSQL-1-4).
-- Copied unchanged so this project can be built from an empty database:
--   * products table      : Exercise 1 (it was created in psql and documented in the 1-4 README)
--   * 001_create_warehouses.sql and 002_create_inventory.sql : Exercise 2 migrations
-- Run once on an empty warehouse_training database, before migrations 003-006.

-- products (Exercise 1)
CREATE TABLE products (
  id          integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sku         text NOT NULL UNIQUE,
  name        text NOT NULL,
  unit_price  numeric(10,2) NOT NULL CHECK (unit_price >= 0),
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- migrations/001_create_warehouses.sql (Exercise 2)
CREATE TABLE warehouses (
  id        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name      text NOT NULL UNIQUE,
  location  text
);

-- migrations/002_create_inventory.sql (Exercise 2)
CREATE TABLE inventory (
  warehouse_id  integer NOT NULL REFERENCES warehouses(id),
  product_id    integer NOT NULL REFERENCES products(id),
  on_hand       integer NOT NULL DEFAULT 0 CHECK (on_hand >= 0),
  reserved      integer NOT NULL DEFAULT 0 CHECK (reserved >= 0),
  available     integer GENERATED ALWAYS AS (on_hand - reserved) STORED,
  PRIMARY KEY (warehouse_id, product_id),
  CONSTRAINT reserved_within_on_hand CHECK (reserved <= on_hand)
);
