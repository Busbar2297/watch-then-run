BEGIN;
CREATE TABLE IF NOT EXISTS lab_orders (
  id integer PRIMARY KEY,
  status text NOT NULL
);
INSERT INTO lab_orders (id, status) VALUES (42, 'confirmed')
ON CONFLICT (id) DO UPDATE SET status = EXCLUDED.status;
COMMIT;
