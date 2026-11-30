"""Telegram SOS delivery with a fake urlopen: no network is touched."""
import io
import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest
from conftest import REPO

from safetrip.data import load_dataset
from safetrip.server import App, make_handler
from safetrip.telegram import TelegramConfig, TelegramError, chat_ids, full_text, send_sos


class FakeTelegram:
    """Records requests; answers like the Bot API."""

    def __init__(self, fail_methods=(), offline=False, reply=None):
        self.calls = []
        self.fail = set(fail_methods)
        self.offline = offline
        self.reply = reply

    def __call__(self, req, timeout=None):
        if self.offline:
            raise OSError("network unreachable")
        url = req.full_url
        body = json.loads(req.data.decode())
        self.calls.append((url, body, dict(req.header_items())))
        if self.reply is not None:
            out = self.reply
        else:
            method = url.rsplit("/", 1)[-1]
            out = ({"ok": False, "description": "Bad Request: chat not found"} if method in self.fail
                   else {"ok": True, "result": {"message_id": 42}})
        return _Resp(json.dumps(out).encode())


class _Resp(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.close()


DIRECT = TelegramConfig(token="123:ABC", chat_id="-100500")
SOS = "SOS ~43.6000N 51.9100E | 4ppl 1car 4X4 | water 6L | back by 30.11 18:00 | car broke down"


def test_config_from_env():
    assert TelegramConfig.from_env({}).mode is None
    assert TelegramConfig.from_env({"SAFETRIP_TG_TOKEN": "t", "SAFETRIP_TG_CHAT": "1"}).mode == "direct"
    assert TelegramConfig.from_env({"SAFETRIP_TG_RELAY": "https://r.example"}).mode == "relay"


def test_direct_sends_text_then_location():
    fake = FakeTelegram()
    r = send_sos(DIRECT, SOS, details={"trip": "T-001", "empty": None}, lat=43.6, lon=51.91, accuracy_m=5000,
                 opener=fake)
    assert r == {"ok": True, "mode": "direct", "message_id": 42, "location_sent": True}
    (u1, b1, _), (u2, b2, _) = fake.calls
    assert u1 == "https://api.telegram.org/bot123:ABC/sendMessage"
    assert b1 == {"chat_id": "-100500", "text": SOS + "\ntrip: T-001"}       # SMS line first, empty details dropped
    assert u2.endswith("/sendLocation")
    assert b2 == {"chat_id": "-100500", "latitude": 43.6, "longitude": 51.91, "horizontal_accuracy": 1500.0}


def test_no_coordinates_means_text_only():
    fake = FakeTelegram()
    r = send_sos(DIRECT, SOS, opener=fake)
    assert r["location_sent"] is False and len(fake.calls) == 1


def test_location_failure_does_not_fail_the_sos():
    fake = FakeTelegram(fail_methods={"sendLocation"})
    assert send_sos(DIRECT, SOS, lat=43.6, lon=51.91, opener=fake)["ok"] is True


def test_errors_raise_so_the_sos_stays_prepared():
    with pytest.raises(TelegramError, match="chat not found"):
        send_sos(DIRECT, SOS, opener=FakeTelegram(fail_methods={"sendMessage"}))
    with pytest.raises(TelegramError, match="no connection"):
        send_sos(DIRECT, SOS, opener=FakeTelegram(offline=True))
    with pytest.raises(TelegramError, match="not configured"):
        send_sos(TelegramConfig(), SOS, opener=FakeTelegram())
    with pytest.raises(TelegramError, match="empty"):
        send_sos(DIRECT, "  ", opener=FakeTelegram())


def test_relay_mode_posts_payload_with_secret():
    fake = FakeTelegram(reply={"ok": True, "message_id": 7, "location_sent": True})
    cfg = TelegramConfig(relay_url="https://relay.example/sos", secret="s3")
    r = send_sos(cfg, SOS, details={"trip": "T-001"}, lat=43.6, lon=51.91, opener=fake)
    assert r == {"ok": True, "mode": "relay", "message_id": 7, "location_sent": True}
    url, body, headers = fake.calls[0]
    assert url == "https://relay.example/sos"
    assert body["text"] == SOS and body["lat"] == 43.6 and body["details"] == {"trip": "T-001"}
    assert headers.get("X-safetrip-secret") == "s3"


def test_full_text_is_capped():
    assert len(full_text("x" * 5000)) == 4096


def test_chat_ids_from_updates():
    fake = FakeTelegram(reply={"ok": True, "result": [
        {"update_id": 1, "message": {"chat": {"id": -100500, "type": "supergroup", "title": "Rescue"}}},
        {"update_id": 2, "message": {"chat": {"id": -100500, "type": "supergroup", "title": "Rescue"}}}]})
    assert chat_ids("123:ABC", opener=fake) == [{"chat_id": -100500, "type": "supergroup", "title": "Rescue"}]


def _serve(app):
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(app))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


def _post(url, body, headers=None):
    req = urllib.request.Request(url, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read())


def test_server_relays_to_telegram_and_checks_secret():
    fake = FakeTelegram()
    cfg = TelegramConfig(token="123:ABC", chat_id="-100500", secret="s3")
    httpd, base = _serve(App(load_dataset(REPO / "data"), telegram=cfg, opener=fake))
    try:
        code, r = _post(base + "/sos/telegram", {"text": SOS, "lat": 43.6, "lon": 51.91})
        assert code == 403 and r["ok"] is False and not fake.calls
        code, r = _post(base + "/sos/telegram", {"text": SOS, "lat": 43.6, "lon": 51.91},
                        {"X-SafeTrip-Secret": "s3"})
        assert code == 200 and r["ok"] is True and r["location_sent"] is True
        with urllib.request.urlopen(base + "/telegram/status", timeout=5) as resp:
            assert json.loads(resp.read()) == {"configured": True, "mode": "direct"}
        with urllib.request.urlopen(base + "/graph/geojson", timeout=5) as resp:
            g = json.loads(resp.read())
        assert sorted(f["properties"]["id"] for f in g["features"]) == ["AB", "BC"]
    finally:
        httpd.shutdown()


def test_server_reports_unconfigured_telegram():
    httpd, base = _serve(App(load_dataset(REPO / "data"), telegram=TelegramConfig(), opener=FakeTelegram()))
    try:
        code, r = _post(base + "/sos/telegram", {"text": SOS})
        assert code == 502 and "not configured" in r["error"]
    finally:
        httpd.shutdown()
