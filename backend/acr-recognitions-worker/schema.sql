CREATE TABLE IF NOT EXISTS recognitions (
  idempotency_key TEXT PRIMARY KEY NOT NULL,
  device_id TEXT NOT NULL,
  title TEXT NOT NULL,
  confidence REAL NOT NULL,
  payload_json TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS recognition_delivery_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  idempotency_key TEXT NOT NULL,
  outcome TEXT NOT NULL CHECK (outcome IN ('accepted', 'duplicate')),
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_recognition_delivery_events_outcome
  ON recognition_delivery_events(outcome);
