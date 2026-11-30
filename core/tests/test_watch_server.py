"""Server-side dead-man's switch and the new map/package endpoints."""
import hashlib
import json
import threading
import urllib.request
from datetime import datetime, timedelta, timezone
from http.server import ThreadingHTTPServer

import pytest
from conftest import REPO
from test_telegram import FakeTelegram, _post

from safetrip.data import load_dataset
from safetrip.server import App, make_handler
from safetrip.telegram import TelegramConfig
from safetrip.watch import WatchError, WatchStore

AKT = timezone(timedelta(hours=5))
T0 = datetime(2026, 11, 29, 12, 0, tzinfo=AKT)
CFG = TelegramConfig(token="123:ABC", chat_id="-100500")
ARM = {"trip_id": "T-001", "return_by": "2026-11-29T18:00:00+05:00", "text": "SOS ~43.6N 51.9E | 2ppl",
       "details": {"people": 2}, "lat": 43.6, "lon": 51.91}


def test_watch_lifecycle_and_retry(tmp_path):
    store = WatchStore(tmp_path / "w.json")
    w = store.arm(ARM, now=T0)
    assert w["state"] == "armed"
    assert store.run_due(CFG, now=T0 + timedelta(hours=5), opener=FakeTelegram()) == []   # not due yet
    store.update(w["id"], {"lat": 43.7, "lon": 52.0}, now=T0 + timedelta(hours=1))
    # due, but Telegram unreachable -> stays armed, retried later
    r = store.run_due(CFG, now=T0 + timedelta(hours=7), opener=FakeTelegram(offline=True))
    assert r[0]["state"] == "armed" and "no connection" in r[0]["last_error"]
    fake = FakeTelegram()
    r = store.run_due(CFG, now=T0 + timedelta(hours=7, minutes=1), opener=fake)
    assert r[0]["state"] == "sent" and r[0]["attempts"] == 2
    text = fake.calls[0][1]["text"]
    assert text.startswith(ARM["text"]) and "no check-in" in text and "trip: T-001" in text
    assert fake.calls[1][1]["latitude"] == 43.7                     # last known position is used
    assert WatchStore(tmp_path / "w.json").get(w["id"])["state"] == "sent"   # persisted


def test_watch_checkin_and_validation(tmp_path):
    store = WatchStore()
    w = store.arm(ARM, now=T0)
    assert store.checkin(w["id"])["state"] == "cancelled"
    assert store.run_due(CFG, now=T0 + timedelta(days=1), opener=FakeTelegram()) == []
    with pytest.raises(WatchError):
        store.arm({**ARM, "return_by": "2026-11-29T11:00:00+05:00"}, now=T0)
    with pytest.raises(WatchError):
        store.arm({**ARM, "return_by": "2026-11-29T18:00:00"}, now=T0)      # no offset
    with pytest.raises(WatchError):
        store.arm({**ARM, "text": " "}, now=T0)


@pytest.fixture
def server():
    app = App(load_dataset(REPO / "data"), telegram=TelegramConfig(secret="s3"), opener=FakeTelegram())
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(app))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield app, f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _get(url):
    with urllib.request.urlopen(url, timeout=5) as r:
        return r.status, r.read(), dict(r.headers)


def test_watch_endpoints_need_secret(server):
    _, base = server
    future = (datetime.now(AKT) + timedelta(hours=3)).isoformat()
    code, r = _post(base + "/sos/watch", {**ARM, "return_by": future})
    assert code == 403
    code, r = _post(base + "/sos/watch", {**ARM, "return_by": future}, {"X-SafeTrip-Secret": "s3"})
    assert code == 200 and r["watch"]["state"] == "armed" and r["telegram_configured"] is False
    wid = r["watch"]["id"]
    code, r = _post(base + "/sos/watch/update", {"id": wid, "lat": 1.0, "lon": 2.0}, {"X-SafeTrip-Secret": "s3"})
    assert r["watch"]["lat"] == 1.0
    code, r = _post(base + "/sos/watch/checkin", {"id": wid}, {"X-SafeTrip-Secret": "s3"})
    assert r["watch"]["state"] == "cancelled"
    req = urllib.request.Request(f"{base}/sos/watch?id={wid}", headers={"X-SafeTrip-Secret": "s3"})
    with urllib.request.urlopen(req, timeout=5) as resp:
        assert json.loads(resp.read())["watch"]["state"] == "cancelled"


def test_map_endpoints(server):
    app, base = server
    _, body, _ = _get(base + "/graph/nearest?lat=43.61&lon=51.9")
    assert json.loads(body)["id"] == "B"
    _, body, _ = _get(base + "/graph/nodes")
    nodes = json.loads(body)
    assert [n["id"] for n in nodes] == ["A", "B", "C"] and nodes[2]["type"] == "settlement"
    code, r = _post(base + "/assess", app.ds.trips["T-001"])
    assert r["result"]["risk"] == "red"
    assert r["route"] == [[51.17, 43.65], [51.91, 43.6], [51.91, 43.6], [52.28, 43.56]]


def test_package_file_download(server):
    app, base = server
    f = next(x for x in app.manifest()["files"] if x["path"].endswith("roads.geojson"))
    _, body, headers = _get(f"{base}/package/file?path={f['path']}")
    assert hashlib.sha256(body).hexdigest() == f["sha256"] == headers["X-SHA256"]
    with pytest.raises(urllib.error.HTTPError):
        _get(f"{base}/package/file?path=../core/safetrip/server.py")
