-- Full-text index over KB text (BM25 via FTS5's built-in bm25()).
-- Requires an SQLite build with FTS5. On mobile, sqflite's system SQLite may lack FTS5;
-- bundling SQLite (e.g. sqlite3_flutter_libs) is a decision left to the team.
CREATE VIRTUAL TABLE IF NOT EXISTS place_fts USING fts5(
  place_id UNINDEXED,
  field    UNINDEXED,
  lang     UNINDEXED,
  text,
  tokenize = 'unicode61'
);
