"""Server-side dead-man's switch ("watch") for the Telegram SOS relay.

Why: when the control time passes, the phone is usually exactly where there
is no signal, so it cannot send anything. Before departure (while online) the
app registers a watch here: trip, control time, the composed SOS text, group
facts and the last known position. If no check-in arrives by the control time,
THIS process sends the SOS to the Telegram group, and retries until it gets
through. The phone can update the position or check in whenever it briefly
has signal.

This only helps if `safetrip serve` runs on a machine that stays online
(a laptop at base for the demo, a small server for real use) and the phone can
reach it. States: armed -> sent | cancelled (same names as plan section 7).

Watches are kept in a JSON file so a restart does not forget them.
"""
from __future__ import annotations

import json
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path

from .telegram import TelegramConfig, TelegramError, send_sos


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _parse(ts: str) -> datetime:
    d = datetime.fromisoformat(ts)
    if d.tzinfo is None:
        raise ValueError("return_by needs a UTC offset, e.g. 2026-11-30T18:00:00+05:00")
    return d


class WatchError(ValueError):
    pass


class WatchStore:
    def __init__(self, path: str | Path | None = None):
        self.path = Path(path) if path else None
        self.lock = threading.Lock()
        self.items: dict[str, dict] = {}
        if self.path and self.path.exists():
            try:
                self.items = {w["id"]: w for w in json.loads(self.path.read_text(encoding="utf-8"))}
            except (ValueError, KeyError):
                self.items = {}

    def _save(self):
        if self.path:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(list(self.items.values()), ensure_ascii=False, indent=1), encoding="utf-8")
            tmp.replace(self.path)

    def arm(self, body: dict, now: datetime | None = None) -> dict:
        now = now or _now()
        text = (body.get("text") or "").strip()
        if not text:
            raise WatchError("text (the composed SOS) is required")
        try:
            rb = _parse(body.get("return_by") or "")
        except ValueError as exc:
            raise WatchError(f"bad return_by: {exc}") from None
        if rb <= now:
            raise WatchError("return_by must be in the future")
        w = {"id": uuid.uuid4().hex[:12], "state": "armed", "trip_id": body.get("trip_id"),
             "return_by": rb.isoformat(), "text": text, "details": body.get("details") or {},
             "lat": body.get("lat"), "lon": body.get("lon"), "accuracy_m": body.get("accuracy_m"),
             "created_at": now.isoformat(), "updated_at": now.isoformat(), "attempts": 0, "last_error": None}
        with self.lock:
            self.items[w["id"]] = w
            self._save()
        return dict(w)

    def get(self, wid: str) -> dict:
        w = self.items.get(wid or "")
        if not w:
            raise WatchError(f"unknown watch id {wid!r}")
        return w

    def update(self, wid: str, body: dict, now: datetime | None = None) -> dict:
        """Last known position / refreshed text while still armed."""
        with self.lock:
            w = self.get(wid)
            if w["state"] != "armed":
                raise WatchError(f"watch is {w['state']}")
            for k in ("lat", "lon", "accuracy_m", "text"):
                if body.get(k) is not None:
                    w[k] = body[k]
            w["updated_at"] = (now or _now()).isoformat()
            self._save()
            return dict(w)

    def checkin(self, wid: str, now: datetime | None = None) -> dict:
        with self.lock:
            w = self.get(wid)
            if w["state"] == "armed":
                w["state"] = "cancelled"
                w["updated_at"] = (now or _now()).isoformat()
                self._save()
            return dict(w)

    def run_due(self, cfg: TelegramConfig, now: datetime | None = None, opener=None) -> list[dict]:
        """Send every armed watch whose control time has passed. Failed sends stay
        armed and are retried on the next call. Returns the watches touched."""
        now = now or _now()
        touched = []
        with self.lock:
            due = [w for w in self.items.values() if w["state"] == "armed" and _parse(w["return_by"]) < now]
        for w in due:
            details = {"trip": w.get("trip_id"), **(w.get("details") or {}),
                       "reason": "no check-in by the control time (sent by the SafeTrip relay)",
                       "last position update": w.get("updated_at")}
            kwargs = {"opener": opener} if opener else {}
            try:
                r = send_sos(cfg, w["text"], details=details, lat=w.get("lat"), lon=w.get("lon"),
                             accuracy_m=w.get("accuracy_m"), **kwargs)
                with self.lock:
                    w.update(state="sent", sent_at=now.isoformat(), message_id=r.get("message_id"),
                             attempts=w["attempts"] + 1, last_error=None, updated_at=now.isoformat())
            except TelegramError as exc:
                with self.lock:
                    w.update(attempts=w["attempts"] + 1, last_error=str(exc), updated_at=now.isoformat())
            touched.append(dict(w))
        if due:
            with self.lock:
                self._save()
        return touched


def start_watch_thread(store: WatchStore, cfg: TelegramConfig, interval_s: float = 30.0) -> threading.Event:
    stop = threading.Event()

    def loop():
        while not stop.wait(interval_s):
            for w in store.run_due(cfg):
                status = "SENT" if w["state"] == "sent" else f"retry later ({w['last_error']})"
                print(f"[watch] control time passed for {w.get('trip_id') or w['id']}: {status}", flush=True)

    threading.Thread(target=loop, daemon=True, name="sos-watch").start()
    return stop
