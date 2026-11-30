-- SafeTrip shared SQLite schema (core tables).
-- Used by core/ (Python, built from the JSONL/GeoJSON/CSV sources) and by mobile/ (Flutter, sqflite).
-- Keep this file free of FTS5 so it runs on any SQLite build; search index lives in 002_fts.sql.

CREATE TABLE IF NOT EXISTS places (
  id           TEXT PRIMARY KEY,
  type         TEXT NOT NULL,
  node         TEXT,
  lon          REAL,
  lat          REAL,
  synthetic    INTEGER NOT NULL DEFAULT 0,
  source       TEXT NOT NULL,
  source_date  TEXT NOT NULL,
  record_json  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS place_names (
  place_id  TEXT NOT NULL REFERENCES places(id),
  lang      TEXT NOT NULL,
  name      TEXT NOT NULL,
  norm      TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS place_names_norm ON place_names(norm);

CREATE TABLE IF NOT EXISTS place_fields (
  place_id    TEXT NOT NULL REFERENCES places(id),
  field       TEXT NOT NULL,
  lang        TEXT NOT NULL,
  text        TEXT NOT NULL,
  translated  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (place_id, field, lang)
);

CREATE TABLE IF NOT EXISTS edges (
  id            TEXT PRIMARY KEY,
  from_node     TEXT NOT NULL,
  to_node       TEXT NOT NULL,
  length_km     REAL NOT NULL,
  surface       TEXT NOT NULL,
  offroad       INTEGER NOT NULL DEFAULT 0,
  requires_4wd  INTEGER NOT NULL DEFAULT 0,
  no_coverage   INTEGER NOT NULL DEFAULT 0,
  sor           INTEGER NOT NULL DEFAULT 0,
  open_terrain  INTEGER NOT NULL DEFAULT 0,
  restricted    INTEGER NOT NULL DEFAULT 0,
  zone          TEXT,
  geometry_json TEXT
);
CREATE INDEX IF NOT EXISTS edges_from ON edges(from_node);

CREATE TABLE IF NOT EXISTS mitigations (
  code           TEXT NOT NULL,
  factor         TEXT NOT NULL,
  param          TEXT NOT NULL DEFAULT '',
  condition      TEXT NOT NULL DEFAULT 'always',
  text_ru        TEXT NOT NULL,
  text_kk        TEXT NOT NULL,
  text_en        TEXT NOT NULL,
  native_review  TEXT NOT NULL DEFAULT 'pending',
  PRIMARY KEY (code, factor)
);

CREATE TABLE IF NOT EXISTS trips (
  trip_id      TEXT PRIMARY KEY,
  record_json  TEXT NOT NULL,
  updated_at   TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS assessments (
  trip_id      TEXT NOT NULL,
  created_at   TEXT NOT NULL,
  risk         TEXT NOT NULL,
  result_json  TEXT NOT NULL
);

-- Single-row SOS / dead-man's-switch state (the control time must survive app restarts).
CREATE TABLE IF NOT EXISTS sos_state (
  id          INTEGER PRIMARY KEY CHECK (id = 1),
  state       TEXT NOT NULL,          -- idle | armed | prepared | sent | cancelled
  trip_id     TEXT,
  return_by   TEXT,                   -- control time, ISO 8601 +05:00
  text        TEXT,                   -- prepared SOS text (<= 160 Latin chars)
  reason      TEXT,
  updated_at  TEXT NOT NULL
);

-- App-only key/value store (settings, Telegram outbox, server watch id, package index).
-- Unused by the Python core; kept here so the phone and the CLI share one schema file.
CREATE TABLE IF NOT EXISTS app_kv (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
