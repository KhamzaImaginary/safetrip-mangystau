#!/usr/bin/env python3
"""Builds the data file the phone app computes with, fully offline:

    python tools/build_app_data.py [--osm data_mangystau]

writes mobile/assets/engine/mangystau.json (compact JSON, read by mobile/lib/core/dataset.dart):

  v           format version (2)
  meta        source, data date, licence, bbox
  nodes       graph node ids
  nxy         node coordinates, delta-encoded integers in 1e-6 degrees: x0, y0, dx1, dy1, ...
  strs        string table (road names, highway classes, zones)
  pieces      road geometry, shared by both directions of a road:
              [kind, surface, name_str, x0, y0, dx1, dy1, ...] (1e-5 degrees, delta-encoded)
              kind 0 major, 1 minor, 2 track; surface 0 asphalt, 1 grader, 2 dirt, 3 offroad
  eids        edge ids (same as geo/roads.geojson)
  edges       [src, dst, length_km, surface, flags, piece, reversed, name_str, highway_str, zone_str]
              flags: 1 offroad, 2 requires_4wd, 4 no_coverage, 8 sor, 16 open_terrain, 32 restricted
  places      KB place records (kb/places.jsonl) - OSM import + the synthetic T-001 demo points
  mitigations mitigations.csv rows
  areas       sea, islands, water, town, industrial, salt, green rings (1e-5 deg deltas; drawing only)

The synthetic T-001 demo graph (data/) is always included, on its own unconnected network, so
the brief's example works in the app. Standard library only.
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SURF = {"asphalt": 0, "grader": 1, "dirt": 2, "offroad": 3}
MAJOR = {"motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
         "secondary", "secondary_link"}
FLAGS = (("offroad", 1), ("requires_4wd", 2), ("no_coverage", 4), ("sor", 8), ("open_terrain", 16),
         ("restricted", 32))


def _delta(points, scale):
    out, px, py = [], 0, 0
    for x, y in points:
        ix, iy = round(x * scale), round(y * scale)
        out += [ix - px, iy - py]
        px, py = ix, iy
    return out


def _features(path: Path) -> list:
    return json.loads(path.read_text(encoding="utf-8")).get("features", [])


def _jsonl(path: Path) -> list:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def _mitigations(path: Path) -> list:
    rows = []
    with open(path, encoding="utf-8", newline="") as fh:
        for r in csv.DictReader(fh):
            rows.append({"code": r["code"].strip(), "factor": r["factor"].strip(),
                         "param": (r.get("param") or "").strip(), "condition": (r.get("condition") or "always").strip(),
                         "text": {k: (r.get(f"text_{k}") or "").strip() for k in ("ru", "kk", "en")}})
    return rows


def build(osm_dir: Path | None, demo_dir: Path, out_path: Path) -> dict:
    feats = list(_features(demo_dir / "geo" / "roads.geojson"))
    places = _jsonl(demo_dir / "kb" / "places.jsonl")
    meta = {"source": "synthetic T-001 demo (brief section 5.1)", "source_date": None, "bbox": None,
            "license": None, "demo_nodes": ["A", "B", "C"]}
    areas = {}
    if osm_dir:
        osm_geo = json.loads((osm_dir / "geo" / "roads.geojson").read_text(encoding="utf-8"))
        m = osm_geo.get("metadata", {})
        meta.update({"source": m.get("source"), "source_date": m.get("source_date"), "bbox": m.get("bbox"),
                     "license": m.get("license"), "heuristics": m.get("heuristics")})
        demo_ids = {f["properties"]["id"] for f in feats}
        clash = [f["properties"]["id"] for f in osm_geo["features"] if f["properties"]["id"] in demo_ids]
        if clash:
            raise SystemExit(f"edge id clash between datasets: {clash[:5]}")
        feats += osm_geo["features"]
        places += _jsonl(osm_dir / "kb" / "places.jsonl")
        ap = osm_dir / "geo" / "areas.json"
        if ap.exists():
            a = json.loads(ap.read_text(encoding="utf-8"))
            areas = {k: [_delta(r, 1e5) for r in a.get(k, [])]
                     for k in ("sea", "islands", "water", "town", "industrial", "salt", "green")}

    strs, str_ix = [""], {"": 0}

    def s(v) -> int:
        v = str(v or "")
        if v not in str_ix:
            str_ix[v] = len(strs)
            strs.append(v)
        return str_ix[v]

    nodes, node_ix, node_xy = [], {}, []

    def n(nid, c):
        if nid not in node_ix:
            node_ix[nid] = len(nodes)
            nodes.append(nid)
            node_xy.append(c)
        return node_ix[nid]

    pieces, piece_ix, edges, eids = [], {}, [], []
    for f in feats:
        p, cs = f["properties"], [tuple(c[:2]) for c in f["geometry"]["coordinates"]]
        src, dst = n(p["from"], cs[0]), n(p["to"], cs[-1])
        key, rkey = tuple(cs), tuple(reversed(cs))
        rev = 0
        if key in piece_ix:
            pi = piece_ix[key]
        elif rkey in piece_ix:
            pi, rev = piece_ix[rkey], 1
        else:
            hw = p.get("highway", "")
            kind = 0 if (hw in MAJOR or not hw) else (2 if hw == "track" else 1)
            pi = len(pieces)
            piece_ix[key] = pi
            pieces.append([kind, SURF[p["surface"]], s(p.get("name"))] + _delta(cs, 1e5))
        flags = sum(bit for name, bit in FLAGS if p.get(name))
        eids.append(p["id"])
        edges.append([src, dst, p["length_km"], SURF[p["surface"]], flags, pi, rev,
                      s(p.get("name")), s(p.get("highway")), s(p.get("zone"))])

    data = {"v": 2, "meta": meta, "nodes": nodes, "nxy": _delta(node_xy, 1e6), "strs": strs,
            "pieces": pieces, "eids": eids, "edges": edges, "places": places,
            "mitigations": _mitigations(demo_dir / "mitigations.csv"), "areas": areas, "cliffs": []}
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    return {"nodes": len(nodes), "edges": len(edges), "pieces": len(pieces), "places": len(places),
            "areas": {k: len(v) for k, v in areas.items()}, "mb": round(out_path.stat().st_size / 1e6, 2)}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--osm", default="data_mangystau", help="imported OSM dataset folder ('' = demo data only)")
    ap.add_argument("--out", default=str(ROOT / "mobile" / "assets" / "engine" / "mangystau.json"))
    a = ap.parse_args(argv)
    osm = Path(a.osm) if a.osm else None
    if osm and not (osm / "geo" / "roads.geojson").exists():
        print(f"{osm} not found - run: python tasks.py import-map <file>.osm.pbf  (or pass --osm '')", file=sys.stderr)
        return 1
    print(json.dumps(build(osm, ROOT / "data", Path(a.out)), indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
