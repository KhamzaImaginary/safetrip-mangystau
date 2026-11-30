"""tools/build_app_data.py: the compact data file the phone app computes with.
The decoder here mirrors mobile/lib/core/dataset.dart (Dataset.fromAsset)."""
import json
import sys

import pytest
from conftest import REPO
from pbf_writer import write_pbf
from test_osm_import import NODES, WAYS

from safetrip.osm.importer import import_osm

sys.path.insert(0, str(REPO / "tools"))
from build_app_data import build  # noqa: E402

SURF = ["asphalt", "grader", "dirt", "offroad"]
FLAGS = (("offroad", 1), ("requires_4wd", 2), ("no_coverage", 4), ("sor", 8), ("open_terrain", 16), ("restricted", 32))


def undelta(seq, scale):
    out, x, y = [], 0, 0
    for i in range(0, len(seq), 2):
        x += seq[i]
        y += seq[i + 1]
        out.append((x / scale, y / scale))
    return out


def decode(d):
    edges = []
    for eid, (s, t, length, surf, flags, piece, rev, name, hw, zone) in zip(d["eids"], d["edges"]):
        pts = undelta(d["pieces"][piece][3:], 1e5)
        edges.append({"id": eid, "from": d["nodes"][s], "to": d["nodes"][t], "length_km": length,
                      "surface": SURF[surf], **{k: bool(flags & b) for k, b in FLAGS},
                      "coords": pts[::-1] if rev else pts, "name": d["strs"][name], "highway": d["strs"][hw]})
    return edges


@pytest.fixture
def osm_ds(tmp_path):
    write_pbf(tmp_path / "t.osm.pbf", NODES, WAYS)
    import_osm(tmp_path / "t.osm.pbf", tmp_path / "ds", template_dir=REPO / "data")
    return tmp_path / "ds"


def test_round_trip_matches_the_imported_graph(osm_ds, tmp_path):
    out = tmp_path / "app.json"
    st = build(osm_ds, REPO / "data", out)
    d = json.loads(out.read_text(encoding="utf-8"))
    assert d["v"] == 2 and st["edges"] == len(d["eids"])
    src = {f["properties"]["id"]: f for f in
           json.loads((osm_ds / "geo" / "roads.geojson").read_text(encoding="utf-8"))["features"]}
    src.update({f["properties"]["id"]: f for f in
                json.loads((REPO / "data" / "geo" / "roads.geojson").read_text(encoding="utf-8"))["features"]})
    got = {e["id"]: e for e in decode(d)}
    assert set(got) == set(src)
    for eid, f in src.items():
        p, e = f["properties"], got[eid]
        assert (e["from"], e["to"], e["length_km"], e["surface"]) == (p["from"], p["to"], p["length_km"], p["surface"])
        assert all(e[k] == bool(p.get(k)) for k, _ in FLAGS)
        flat = [v for pt in e["coords"] for v in pt]
        want = [float(v) for c in f["geometry"]["coordinates"] for v in c[:2]]
        assert flat == pytest.approx(want, abs=1e-5)
    assert len(d["pieces"]) < len(d["eids"])                     # both directions share geometry
    nodes = dict(zip(d["nodes"], undelta(d["nxy"], 1e6)))
    assert nodes["A"] == pytest.approx((51.17, 43.65)) and nodes["n4"] == pytest.approx((52.0, 43.6))
    assert {p["id"] for p in d["places"]} >= {"A", "C", "osm:n8"}
    assert {m["code"] for m in d["mitigations"]} >= {"fuel_at_start", "depart_earlier"}


def test_demo_only(tmp_path):
    st = build(None, REPO / "data", tmp_path / "demo.json")
    assert st["edges"] == 2 and st["areas"] == {}
