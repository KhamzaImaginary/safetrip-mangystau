"""OSM import: a tiny synthetic .osm.pbf written by tests/pbf_writer.py is
imported into a dataset, which the unchanged engine/assistant then use."""
import json

import pytest
from conftest import REPO
from pbf_writer import write_pbf

from safetrip.assistant import Assistant
from safetrip.data import load_dataset, read_jsonl
from safetrip.engine import assess
from safetrip.osm.importer import classify_surface, import_osm, is_road, poi_type
from safetrip.osm.pbf import PbfError, read_extract

NODES = [
    (1, 51.15, 43.65, {}),
    (2, 51.40, 43.66, {}),
    (3, 51.70, 43.62, {}),
    (4, 52.00, 43.60, {}),
    (5, 51.70, 43.40, {}),
    (6, 57.00, 43.60, {}),                                            # outside the bbox
    (7, 51.71, 43.63, {"amenity": "fuel", "brand": "Helios"}),
    (8, 52.01, 43.61, {"place": "village", "name": "Шетпе", "name:kk": "Шетпе"}),
    (9, 53.50, 44.00, {}),
    (10, 53.60, 44.00, {}),
    (11, 51.69, 43.41, {"natural": "spring"}),
    (12, 51.705, 43.405, {"amenity": "place_of_worship", "name": "Бекет-Ата"}),
]
WAYS = [
    (100, [1, 2, 3, 4, 6], {"highway": "primary", "surface": "asphalt", "name": "A-1"}),
    (101, [3, 5], {"highway": "track", "tracktype": "grade4"}),
    (102, [9, 10], {"highway": "residential"}),                      # disconnected -> dropped
    (103, [1, 5], {"highway": "footway"}),                           # not a car road
    (105, [2, 5], {"highway": "tertiary", "oneway": "yes"}),
]


@pytest.fixture(params=[True, False], ids=["dense", "plain"])
def pbf(tmp_path, request):
    p = tmp_path / "test.osm.pbf"
    write_pbf(p, NODES, WAYS, dense=request.param, timestamp=1764374400)
    return p


def test_reader_keeps_bbox_nodes_and_pois(pbf):
    ex = read_extract(pbf, (50.0, 41.0, 56.2, 46.2), way_filter=is_road,
                      poi_filter=lambda t: poi_type(t) is not None)
    assert ex.coord(6) is None and ex.coord(1) == pytest.approx((51.15, 43.65))
    assert sorted(w.id for w in ex.ways) == [100, 101, 102, 105]
    assert sorted(p.id for p in ex.pois) == [7, 8, 11, 12]
    assert ex.timestamp == 1764374400


def test_granularity_is_honoured(tmp_path):
    p = tmp_path / "g.osm.pbf"
    write_pbf(p, NODES, WAYS, granularity=1000)
    ex = read_extract(p, (50, 41, 56.2, 46.2), way_filter=is_road, poi_filter=lambda t: False)
    assert ex.coord(3) == pytest.approx((51.70, 43.62), abs=1e-6)


def test_bad_bbox():
    with pytest.raises(PbfError):
        read_extract("x", (56, 41, 50, 46), way_filter=is_road, poi_filter=is_road)


def test_surface_rules():
    assert classify_surface({"highway": "primary"}) == ("asphalt", False, "inferred")
    assert classify_surface({"highway": "track"}) == ("dirt", False, "inferred")
    assert classify_surface({"highway": "track", "tracktype": "grade1"})[0] == "grader"
    assert classify_surface({"highway": "track", "tracktype": "grade5"}) == ("offroad", True, "inferred")
    assert classify_surface({"highway": "unclassified", "surface": "gravel"}) == ("grader", False, "osm")
    assert classify_surface({"highway": "tertiary", "surface": "sand"}) == ("offroad", True, "osm")
    assert classify_surface({"highway": "primary", "surface": "asphalt", "smoothness": "horrible"})[:2] == \
        ("dirt", True)
    assert not is_road({"highway": "track", "access": "private"})


def test_import_builds_engine_ready_dataset(pbf, tmp_path):
    out = tmp_path / "ds"
    st = import_osm(pbf, out, template_dir=REPO / "data")
    assert st["dropped_disconnected_pieces"] == 1 and st["source_date"] == "2025-11-29"
    g = json.loads((out / "geo" / "roads.geojson").read_text(encoding="utf-8"))
    ids = sorted(f["properties"]["id"] for f in g["features"])
    assert ids == ["w100.0", "w100.0r", "w100.1", "w100.1r", "w100.2", "w100.2r", "w101.0", "w101.0r", "w105.0"]
    by = {f["properties"]["id"]: f["properties"] for f in g["features"]}
    assert by["w100.0"]["from"] == "n1" and by["w100.0"]["to"] == "n2" and by["w100.0"]["surface"] == "asphalt"
    assert by["w100.0"]["length_km"] == pytest.approx(20.2, abs=0.3)
    assert by["w101.0"]["surface"] == "offroad" and by["w101.0"]["requires_4wd"] is True
    assert by["w105.0"]["surface_source"] == "inferred"
    disp = json.loads((out / "geo" / "roads_display.geojson").read_text(encoding="utf-8"))
    assert len(disp["features"]) == 5

    places = {p["id"]: p for p in read_jsonl(out / "kb" / "places.jsonl")}
    assert places["osm:n8"]["type"] == "settlement" and places["osm:n8"]["node"] == "n4"
    assert places["osm:n8"]["names"]["en"] == ["Shetpe", "Шетпе"]
    assert places["osm:n7"]["type"] == "fuel" and places["osm:n7"]["node"] == "n3"
    assert places["osm:n12"]["type"] == "sacred"
    assert places["osm:n11"]["names"]["ru"] == ["Источник воды #11"]
    assert (out / "mitigations.csv").exists() and "ODbL" in (out / "ATTRIBUTION.md").read_text()

    # the unchanged engine and assistant run on the imported data
    ds = load_dataset(out)
    trip = {"trip_id": "OSM-1", "days": [{"day": 1, "nodes": ["n1", "n5"], "start_at": "2026-11-28T09:00:00+05:00"}],
            "vehicle": {"drive": "2WD", "full_range_km": 300, "fuel_fraction": 0.5}, "vehicles": 1, "people": 2,
            "water_l": 30, "weather": {"temp_c": 20, "gust_m_s": 3, "rain_72h_mm": 0}}
    result, _ = assess(trip, ds)
    assert result["risk"] in ("green", "yellow", "red")
    assert result["segments"][0]["id"] == "n1-n5"
    ds.trips["OSM-1"] = trip
    ans, _ = Assistant(ds).ask({"qid": "q", "question": "Где ближайшая заправка?",
                                "context": {"trip_id": "OSM-1", "node": "n1"}})
    assert ans["citations"], ans


def test_server_lists_only_named_nodes_on_a_big_graph(pbf, tmp_path, monkeypatch):
    import safetrip.server as server
    out = tmp_path / "ds"
    import_osm(pbf, out, template_dir=REPO / "data")
    app = server.App(load_dataset(out))
    assert len(app.nodes()) == 5                          # small graph: every node
    monkeypatch.setattr(server, "BIG_GRAPH_NODES", 2)
    named = app.nodes()
    assert {n["id"] for n in named} == {"n3", "n4", "n5"}  # fuel, settlement, sacred site
    assert {n["id"]: n["type"] for n in named}["n4"] == "settlement"
    assert len(app.nodes(all_nodes=True)) == 5
    assert app.nearest(43.401, 51.701)["id"] == "n5"
    assert app.geojson()["name"] == "safetrip_roads_display"


def test_tiny_and_zero_length_pieces_are_kept_with_a_positive_length(tmp_path):
    """Regression: a ~10 cm connector rounded to length 0 and the engine refused the whole graph."""
    nodes = [(1, 51.0, 43.0, {}), (2, 51.000001, 43.0, {}), (3, 51.1, 43.0, {}),
             (4, 51.0, 43.1, {}), (5, 51.0, 43.1, {})]           # 4 and 5: same position
    ways = [(1, [1, 2], {"highway": "service"}),                  # not a car road here
            (2, [1, 2], {"highway": "residential"}),              # ~8 cm
            (3, [2, 3], {"highway": "residential"}),
            (4, [1, 4], {"highway": "residential"}),
            (5, [4, 5], {"highway": "residential"}),              # 0 m between distinct nodes
            (6, [5, 3], {"highway": "residential"})]
    p = tmp_path / "tiny.osm.pbf"
    write_pbf(p, nodes, ways)
    out = tmp_path / "ds"
    import_osm(p, out, template_dir=REPO / "data")
    g = json.loads((out / "geo" / "roads.geojson").read_text(encoding="utf-8"))
    lengths = {f["properties"]["id"]: f["properties"]["length_km"] for f in g["features"]}
    assert all(v > 0 for v in lengths.values())
    assert 0 < lengths["w2.0"] < 0.001 and lengths["w5.0"] == 0.000001
    load_dataset(out)                                              # the engine accepts the graph
