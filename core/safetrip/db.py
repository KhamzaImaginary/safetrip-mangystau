"""SQLite data layer: builds the shared schema (schemas/sqlite/*.sql) from the
JSONL/GeoJSON/CSV sources. Used in-memory by `ask`, and on disk by
`safetrip build-db` to produce the database shipped in the offline package."""
from __future__ import annotations

import json
import sqlite3
from datetime import datetime
from pathlib import Path

from .data import SCHEMA_DIR, Dataset
from .fmt import TZ
from .text import norm


def has_fts5(conn: sqlite3.Connection) -> bool:
    try:
        conn.execute("CREATE VIRTUAL TABLE temp.__fts5_probe USING fts5(x)")
        conn.execute("DROP TABLE temp.__fts5_probe")
        return True
    except sqlite3.OperationalError:
        return False


def connect(path: str | Path = ":memory:") -> sqlite3.Connection:
    conn = sqlite3.connect(str(path))
    conn.row_factory = sqlite3.Row
    conn.executescript((SCHEMA_DIR / "sqlite" / "001_core.sql").read_text(encoding="utf-8"))
    if has_fts5(conn):
        conn.executescript((SCHEMA_DIR / "sqlite" / "002_fts.sql").read_text(encoding="utf-8"))
    return conn


def load(conn: sqlite3.Connection, ds: Dataset) -> None:
    fts = has_fts5(conn)
    with conn:
        for tbl in ("places", "place_names", "place_fields", "edges", "mitigations", "trips"):
            conn.execute(f"DELETE FROM {tbl}")
        if fts:
            conn.execute("DELETE FROM place_fts")
        for p in ds.places.values():
            lon, lat = (p.get("coordinates") or [None, None])[:2]
            conn.execute("INSERT INTO places VALUES (?,?,?,?,?,?,?,?,?)",
                         (p["id"], p.get("type", ""), p.get("node"), lon, lat, int(bool(p.get("synthetic"))),
                          p.get("source", ""), p.get("source_date", ""), json.dumps(p, ensure_ascii=False)))
            for lang, names in (p.get("names") or {}).items():
                for n in names:
                    conn.execute("INSERT INTO place_names VALUES (?,?,?,?)", (p["id"], lang, n, norm(n)))
            for field, versions in (p.get("fields") or {}).items():
                translated = set(versions.get("translated") or [])
                for lang in ("ru", "kk", "en"):
                    text = versions.get(lang)
                    if not text:
                        continue
                    conn.execute("INSERT INTO place_fields VALUES (?,?,?,?,?)",
                                 (p["id"], field, lang, text, int(lang in translated)))
                    if fts:
                        names = " ".join(sum((p.get("names") or {}).values(), []))
                        conn.execute("INSERT INTO place_fts VALUES (?,?,?,?)",
                                     (p["id"], field, lang, norm(f"{names} {text}")))
        for e in ds.graph.edges.values():
            conn.execute("INSERT INTO edges VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (e.id, e.src, e.dst, e.length_km, e.surface, int(e.offroad), int(e.requires_4wd),
                          int(e.no_coverage), int(e.sor), int(e.open_terrain), int(e.restricted), e.zone,
                          json.dumps({"type": "LineString", "coordinates": [list(c) for c in e.coords]})))
        for m in ds.mitigations:
            conn.execute("INSERT OR REPLACE INTO mitigations VALUES (?,?,?,?,?,?,?,?)",
                         (m.code, m.factor, m.param, m.condition, m.text["ru"], m.text["kk"], m.text["en"],
                          m.native_review))
        now = datetime.now(TZ).isoformat(timespec="seconds")
        for tid, t in ds.trips.items():
            conn.execute("INSERT OR REPLACE INTO trips VALUES (?,?,?)", (tid, json.dumps(t, ensure_ascii=False), now))


def build_file(ds: Dataset, out: str | Path) -> Path:
    out = Path(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        out.unlink()
    conn = connect(out)
    load(conn, ds)
    conn.execute("VACUUM")
    conn.close()
    return out
