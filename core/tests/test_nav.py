"""Offline navigation: snapping, fastest path, 2WD avoidance, turn-by-turn steps."""
import pytest
from conftest import REPO
from pbf_writer import write_pbf
from test_osm_import import NODES, WAYS
from test_telegram import _post

from safetrip.data import load_dataset
from safetrip.nav import NavError, instruction, plan_route, snap, turn_modifier
from safetrip.osm.importer import import_osm


@pytest.fixture(scope="module")
def ds(tmp_path_factory):
    d = tmp_path_factory.mktemp("nav")
    write_pbf(d / "t.osm.pbf", NODES, WAYS)
    import_osm(d / "t.osm.pbf", d / "ds", template_dir=REPO / "data")
    return load_dataset(d / "ds")


def test_snap_and_errors(ds):
    assert snap(ds, 43.651, 51.151)[0] == "n1"
    with pytest.raises(NavError):
        snap(ds, 50.0, 70.0)                          # far from every road
    with pytest.raises(NavError):
        plan_route(ds, [{"node": "n1"}])


def test_straight_route_has_depart_and_arrive_only(ds):
    r = plan_route(ds, [{"lat": 43.65, "lon": 51.15}, {"place": "osm:n8"}])   # Shetpe, on A-1
    assert [s["type"] for s in r["steps"]] == ["depart", "arrive"]
    assert r["steps"][0]["instruction"]["ru"] == "Начните движение по «A-1»"
    assert r["distance_km"] == pytest.approx(sum(l["distance_km"] for l in r["legs"]))
    assert r["coords"][0] == [51.15, 43.65] and r["coords"][-1] == [52.0, 43.6]


def test_turn_at_junction_and_2wd_avoids_4wd_track(ds):
    r = plan_route(ds, [{"node": "n1"}, {"node": "n5"}], drive="2WD")
    assert r["edges"] == ["w100.0", "w105.0"]                 # oneway tertiary, not the 4WD track
    turn = r["steps"][1]
    assert turn["type"] == "turn" and turn["modifier"] == "right"
    assert turn["instruction"]["en"] == "Turn right" and turn["instruction"]["kk"] == "Оңға бұрылыңыз"
    back = plan_route(ds, [{"node": "n5"}, {"node": "n2"}], drive="2WD")      # oneway forbids 5->2
    assert back["edges"][0] == "w101.0r"


def test_modifiers_and_texts():
    assert turn_modifier(10) is None and turn_modifier(-30) == "slight left"
    assert turn_modifier(90) == "right" and turn_modifier(-150) == "sharp left" and turn_modifier(179) == "uturn"
    t = instruction("surface", None, "", "dirt")
    assert t["ru"] == "Дорога переходит в грунтовку" and t["en"] == "The road turns into dirt road"


def test_route_endpoint(ds):
    import threading
    from http.server import ThreadingHTTPServer
    from safetrip.server import App, make_handler
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(App(ds)))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{httpd.server_address[1]}"
    try:
        code, r = _post(base + "/route", {"points": [{"node": "n1"}, {"node": "n4"}]})
        assert code == 200 and r["ok"] and r["steps"][-1]["type"] == "arrive"
        code, r = _post(base + "/route", {"points": [{"node": "n1"}, {"lat": 10, "lon": 10}]})
        assert code == 400 and "no road" in r["error"]
    finally:
        httpd.shutdown()
