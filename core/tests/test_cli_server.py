"""CLI file formats, --graph override, and the local JSON server."""
import json
import threading
import urllib.request
from http.server import ThreadingHTTPServer

from conftest import REPO

from safetrip.cli import main
from safetrip.data import load_dataset, read_jsonl
from safetrip.server import App, make_handler


def test_cli_assess_and_ask_write_one_result_per_id(tmp_path):
    out = tmp_path / "assess.jsonl"
    assert main(["assess", "--data-dir", str(REPO / "data"), "--trips", str(REPO / "data" / "trips_t001.jsonl"),
                 "--out", str(out)]) == 0
    rows = read_jsonl(out)
    assert [r["trip_id"] for r in rows] == ["T-001"] and rows[0]["risk"] == "red"
    assert (tmp_path / "assess.calc.jsonl").exists()

    ans = tmp_path / "answers.jsonl"
    assert main(["ask", "--data-dir", str(REPO / "data"), "--questions", str(REPO / "data" / "qa_t001.jsonl"),
                 "--out", str(ans)]) == 0
    rows = read_jsonl(ans)
    qids = [q["qid"] for q in read_jsonl(REPO / "data" / "qa_t001.jsonl")]
    assert [r["qid"] for r in rows] == qids
    assert all(set(r) == {"qid", "answer", "citations", "abstained"} for r in rows)


def test_graph_override(tmp_path):
    g = {"type": "FeatureCollection", "features": [
        {"type": "Feature", "geometry": {"type": "LineString", "coordinates": [[0, 0], [1, 0]]},
         "properties": {"id": "AC", "from": "A", "to": "C", "length_km": 70, "surface": "asphalt"}}]}
    gp = tmp_path / "jury_graph.geojson"
    gp.write_text(json.dumps(g))
    out = tmp_path / "a.jsonl"
    main(["assess", "--data-dir", str(REPO / "data"), "--graph", str(gp),
          "--trips", str(REPO / "data" / "trips_t001.jsonl"), "--out", str(out)])
    r = read_jsonl(out)[0]
    assert r["segments"] == [{"id": "A-C", "distance_km": 70, "drive_min": 70}]
    assert r["risk"] == "green"                          # 70 km < 80 km threshold


def test_check_command_passes():
    assert main(["check", "--data-dir", str(REPO / "data")]) == 0


def test_local_server_round_trip():
    ds = load_dataset(REPO / "data")
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(App(ds)))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{httpd.server_address[1]}"

    def call(path, body=None):
        req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=5) as resp:
            return json.loads(resp.read())

    try:
        assert call("/health")["ok"] is True
        trip = read_jsonl(REPO / "data" / "trips_t001.jsonl")[0]
        assert call("/assess", trip)["result"]["risk"] == "red"
        ans = call("/ask", {"qid": "Q", "question": "Успею ли до заката?",
                            "context": {"trip_id": "T-001", "node": "A", "target": "C",
                                        "now": "2026-11-28T14:00:00+05:00"}})
        assert ans["citations"] == ["calc:T-001#route"]
        assert call("/ref?id=calc:T-001%23route")["margin_min"] == 60
        sos = call("/sos/compose", {"trip_id": "T-001", "node": "C", "water_left_l": 4, "description": "stuck"})
        assert sos["status"] == "prepared" and sos["text"].startswith("SOS ~43.560N 52.280E | 2ppl 1car 4WD")
        assert call("/package")["within_budget"] is True
        assert {n["id"] for n in call("/graph/nodes")} == {"A", "B", "C"}
    finally:
        httpd.shutdown()
