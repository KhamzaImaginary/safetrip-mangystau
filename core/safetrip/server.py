"""Local JSON API over the same core (`safetrip serve`).

The Flutter app talks to this on 127.0.0.1 (or 10.0.2.2 from the Android
emulator). It needs no internet: the brief explicitly allows a pre-started
local server for the demo. Embedding this same Python core inside the app is a
later decision for the team (see README, "On-device engine").

Endpoints
  GET  /health                -> {"ok": true, "version": ...}
  GET  /package               -> offline-package manifest
  GET  /graph/nodes[?all=1]   -> [{"id", "lon", "lat", "name", "type"}]; on a big (imported) graph only
                                 nodes that carry a KB place are listed unless all=1
  GET  /graph/nearest?lat=&lon= -> {"id", "distance_km", "lon", "lat"} nearest graph node (GPS -> node)
  POST /assess   <trip JSON>  -> {"result": ..., "calc": [...], "route": [[lon, lat], ...]}
                                 (result is exactly the brief's format; route is only for drawing)
  POST /ask      <question>   -> verbose answer (lang, intent, missing included)
  GET  /ref?id=<citation>     -> the cited KB field or calculation record
  POST /sos/compose <json>    -> {"status", "text", "length", "missing"}
  GET  /graph/geojson         -> roads for drawing (geo/roads_display.geojson when present)
  GET  /package/file?path=    -> one file listed in the manifest (the app downloads the package with it)
  POST /sos/watch             -> server-side dead-man's switch (see watch.py): arm with
                                 {trip_id, return_by, text, details?, lat?, lon?, accuracy_m?}
  POST /sos/watch/update      -> {id, lat?, lon?, accuracy_m?, text?}   last known position
  POST /sos/watch/checkin     -> {id}  cancels it
  GET  /sos/watch?id=         -> current state (armed | sent | cancelled)
  GET  /content/<name>        -> a content pack from content/<name>.json (download source for the app)
  POST /route  {points: [{lat, lon} | {node} | {place}, ...], drive?}  -> offline route + turn-by-turn steps
  POST /content/pack          -> merge a downloaded pack (e.g. sacred_rules) into the KB, rebuild the assistant
  GET  /telegram/status       -> {"configured": bool, "mode": "direct"|"relay"|null}
  POST /sos/telegram <json>   -> relay for the phone: {text, details, lat, lon, accuracy_m}
                                 -> {"ok": true, "message_id", "location_sent"} or {"ok": false, "error"}
                                 The bot token stays in this process (env SAFETRIP_TG_*), not in the app.
                                 If SAFETRIP_TG_SECRET is set, the X-SafeTrip-Secret header must match.
"""
from __future__ import annotations

import json
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from . import __version__
try:  # the assistant needs sqlite3; keep routing/risk/SOS alive on a Python build without it
    from .assistant import Assistant
    from .assistant.answer import resolve_ref
    _ASSISTANT_IMPORT_ERROR = None
except ImportError as _exc:  # pragma: no cover - only on stripped-down Python builds
    Assistant = resolve_ref = None
    _ASSISTANT_IMPORT_ERROR = str(_exc)
from .data import Dataset
from .engine import assess
from .package import manifest
from .sos import compose
from .telegram import TelegramConfig, TelegramError, send_sos
from .watch import WatchError, WatchStore, start_watch_thread

BIG_GRAPH_NODES = 300


class App:
    def __init__(self, ds: Dataset, telegram: TelegramConfig | None = None, opener=None,
                 watches: WatchStore | None = None):
        self.ds = ds
        self.telegram = telegram if telegram is not None else TelegramConfig.from_env()
        self.opener = opener  # injectable urlopen for tests
        self.watches = watches if watches is not None else WatchStore()
        self.assistant_error = _ASSISTANT_IMPORT_ERROR
        self.assistant = self._make_assistant()
        self.calc: list[dict] = []
        self.lock = threading.Lock()
        self._manifest = None

    def _make_assistant(self):
        if Assistant is None:
            return None
        try:
            return Assistant(self.ds)
        except Exception as exc:  # noqa: BLE001 - report, don't crash the engine
            self.assistant_error = f"{type(exc).__name__}: {exc}"
            return None

    def name(self, node_or_pid: str, lang: str) -> str:
        p = self.ds.places.get(node_or_pid) or next(iter(self.ds.place_by_node(node_or_pid)), None)
        return (p.get("names", {}).get(lang) or [node_or_pid])[0] if p else node_or_pid

    def nodes(self, all_nodes: bool = False):
        place_of: dict[str, dict] = {}
        for p in self.ds.places.values():
            n = p.get("node")
            if n and (n not in place_of or p.get("type") == "settlement"):
                place_of[n] = p
        ids = self.ds.graph.nodes
        if not all_nodes and len(ids) > BIG_GRAPH_NODES:
            ids = set(place_of) & ids
        out = []
        for n in sorted(ids):
            c = self.ds.node_coords(n)
            out.append({"id": n, "lon": c[0] if c else None, "lat": c[1] if c else None,
                        "type": (place_of.get(n) or {}).get("type"),
                        "name": {lang: self.name(n, lang) for lang in ("ru", "kk", "en")}})
        return out

    def nearest(self, lat: float, lon: float):
        from .osm.importer import haversine_km
        best = None
        for n, (x, y) in self.ds.graph.node_coords.items():
            d = haversine_km((lon, lat), (x, y))
            if best is None or d < best[1]:
                best = (n, d, x, y)
        if best is None:
            return None
        return {"id": best[0], "distance_km": round(best[1], 3), "lon": best[2], "lat": best[3]}

    def route(self, trip: dict) -> list[list[float]]:
        """Polyline of the planned route, only for drawing it on the map."""
        pts: list[list[float]] = []
        try:
            for day in trip.get("days") or []:
                ns = [(self.ds.places.get(x) or {}).get("node") or x for x in day.get("nodes") or []]
                for a, b in zip(ns, ns[1:]):
                    for e in self.ds.graph.shortest_path(a, b) or []:
                        cs = list(e.coords) or [c for c in (self.ds.node_coords(e.src),
                                                            self.ds.node_coords(e.dst)) if c]
                        pts += [[c[0], c[1]] for c in cs]
        except Exception:
            return []
        return pts

    def merge_pack(self, pack: dict):
        from .content import merge_pack
        with self.lock:
            r = merge_pack(self.ds, pack)
            self.assistant = self._make_assistant()
        return r

    def manifest(self):
        if self._manifest is None:
            self._manifest = manifest(self.ds)
        return self._manifest

    def package_file(self, rel: str):
        """Path of a manifest file, or None. Only listed files can be fetched."""
        for f in self.manifest()["files"]:
            if f["path"] == rel and self.ds.data_dir:
                return Path(self.ds.data_dir).parent / rel, f
        return None

    def secret_ok(self, header: str | None) -> bool:
        return not self.telegram.secret or header == self.telegram.secret

    def do_watch(self, action: str, body: dict, secret_header: str | None):
        if not self.secret_ok(secret_header):
            return 403, {"ok": False, "error": "bad or missing X-SafeTrip-Secret"}
        try:
            if action == "arm":
                w = self.watches.arm(body)
            elif action == "update":
                w = self.watches.update(body.get("id"), body)
            elif action == "checkin":
                w = self.watches.checkin(body.get("id"))
            else:
                w = dict(self.watches.get(body.get("id")))
            return 200, {"ok": True, "telegram_configured": self.telegram.mode is not None, "watch": w}
        except WatchError as exc:
            return 400, {"ok": False, "error": str(exc)}

    def do_assess(self, trip: dict):
        with self.lock:
            result, calc = assess(trip, self.ds)
            if trip.get("trip_id"):
                self.ds.trips[trip["trip_id"]] = trip
            self.calc += calc
            return {"result": result, "calc": calc, "route": self.route(trip)}

    def do_ask(self, q: dict):
        if self.assistant is None:
            return {"qid": q.get("qid"), "lang": q.get("lang") or "en", "answer":
                    f"The offline assistant is unavailable on this device: {self.assistant_error}",
                    "citations": [], "abstained": True, "missing": ["assistant"]}
        with self.lock:
            out, calc = self.assistant.ask(q)
            self.calc += calc
            return out

    def geojson(self):
        disp = Path(self.ds.data_dir or ".") / "geo" / "roads_display.geojson"
        if disp.exists():
            return json.loads(disp.read_text(encoding="utf-8"))
        feats = []
        for e in self.ds.graph.edges.values():
            coords = [list(c) for c in e.coords] if e.coords else None
            if not coords:
                a, b = self.ds.node_coords(e.src), self.ds.node_coords(e.dst)
                coords = [list(a), list(b)] if a and b else None
            if coords:
                feats.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": coords},
                              "properties": {"id": e.id, "from": e.src, "to": e.dst, "surface": e.surface,
                                             "length_km": e.length_km}})
        return {"type": "FeatureCollection", "features": feats}

    def do_telegram(self, body: dict, secret_header: str | None):
        cfg = self.telegram
        if not self.secret_ok(secret_header):
            return 403, {"ok": False, "error": "bad or missing X-SafeTrip-Secret"}
        kwargs = {"opener": self.opener} if self.opener else {}
        try:
            r = send_sos(cfg, body.get("text") or "", details=body.get("details"), lat=body.get("lat"),
                         lon=body.get("lon"), accuracy_m=body.get("accuracy_m"), **kwargs)
            return 200, r
        except TelegramError as exc:
            return 502, {"ok": False, "error": str(exc)}

    def do_sos(self, body: dict):
        trip = self.ds.trips.get(body.get("trip_id") or "") or {}
        lon, lat, approx = body.get("lon"), body.get("lat"), bool(body.get("approx", False))
        if (lon is None or lat is None) and body.get("node"):
            c = self.ds.node_coords(body["node"])
            if c:
                lon, lat, approx = c[0], c[1], True
        veh = trip.get("vehicle") or {}
        return compose(lon=lon, lat=lat, approx=approx,
                       people=body.get("people", trip.get("people")),
                       vehicles=body.get("vehicles", trip.get("vehicles")),
                       drive=body.get("drive", veh.get("drive")),
                       water_left_l=body.get("water_left_l"), description=body.get("description"),
                       return_by=body.get("return_by"), trip_id=body.get("trip_id"))


def make_handler(app: App):
    class Handler(BaseHTTPRequestHandler):
        server_version = f"SafeTrip/{__version__}"

        def _send(self, code: int, payload):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")       # Flutter web / local dev only
            self.end_headers()
            self.wfile.write(body)

        def _file(self, path: Path, meta: dict):
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(meta["bytes"]))
            self.send_header("X-SHA256", meta["sha256"])
            self.end_headers()
            with open(path, "rb") as fh:
                while chunk := fh.read(1 << 20):
                    self.wfile.write(chunk)

        def _body(self):
            n = int(self.headers.get("Content-Length") or 0)
            return json.loads(self.rfile.read(n).decode("utf-8") or "{}")

        def do_OPTIONS(self):
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, X-SafeTrip-Secret")
            self.end_headers()

        def do_GET(self):
            u = urlparse(self.path)
            try:
                if u.path == "/health":
                    return self._send(200, {"ok": True, "version": __version__, "assistant": app.assistant is not None,
                                            "assistant_error": app.assistant_error,
                                            "edges": len(app.ds.graph.edges), "places": len(app.ds.places)})
                q = parse_qs(u.query)
                if u.path == "/package":
                    return self._send(200, app.manifest())
                if u.path == "/package/file":
                    hit = app.package_file((q.get("path") or [""])[0])
                    if not hit:
                        return self._send(404, {"error": "not a package file"})
                    return self._file(hit[0], hit[1])
                if u.path == "/graph/nodes":
                    return self._send(200, app.nodes(all_nodes=(q.get("all") or ["0"])[0] == "1"))
                if u.path == "/graph/nearest":
                    try:
                        lat, lon = float(q["lat"][0]), float(q["lon"][0])
                    except (KeyError, ValueError):
                        return self._send(400, {"error": "lat and lon are required"})
                    hit = app.nearest(lat, lon)
                    return self._send(200 if hit else 404, hit or {"error": "graph has no coordinates"})
                if u.path.startswith("/content/"):
                    from .data import ROOT
                    name = u.path[len("/content/"):]
                    f = ROOT / "content" / f"{name}.json"
                    if not name.replace("_", "").isalnum() or not f.exists():
                        return self._send(404, {"error": f"no content pack {name!r}"})
                    return self._send(200, json.loads(f.read_text(encoding="utf-8")))
                if u.path == "/sos/watch":
                    return self._send(*app.do_watch("get", {"id": (q.get("id") or [""])[0]},
                                                    self.headers.get("X-SafeTrip-Secret")))
                if u.path == "/graph/geojson":
                    return self._send(200, app.geojson())
                if u.path == "/telegram/status":
                    return self._send(200, {"configured": app.telegram.mode is not None, "mode": app.telegram.mode})
                if u.path == "/ref":
                    ref = (parse_qs(u.query).get("id") or [""])[0]
                    if resolve_ref is None:
                        return self._send(503, {"error": app.assistant_error})
                    found = resolve_ref(ref, app.ds, app.calc)
                    return self._send(200 if found else 404, found or {"error": f"unknown citation {ref}"})
                return self._send(404, {"error": "not found"})
            except Exception as exc:  # keep the demo server alive
                return self._send(500, {"error": str(exc)})

        def do_POST(self):
            u = urlparse(self.path)
            try:
                body = self._body()
                if u.path == "/assess":
                    return self._send(200, app.do_assess(body))
                if u.path == "/ask":
                    return self._send(200, app.do_ask(body))
                if u.path == "/sos/compose":
                    return self._send(200, app.do_sos(body))
                if u.path == "/route":
                    from .nav import NavError, plan_route
                    try:
                        return self._send(200, plan_route(app.ds, body.get("points") or [], body.get("drive") or "4WD"))
                    except NavError as exc:
                        return self._send(400, {"ok": False, "error": str(exc)})
                if u.path == "/content/pack":
                    try:
                        return self._send(200, {"ok": True, **app.merge_pack(body)})
                    except ValueError as exc:
                        return self._send(400, {"ok": False, "error": str(exc)})
                if u.path == "/sos/telegram":
                    return self._send(*app.do_telegram(body, self.headers.get("X-SafeTrip-Secret")))
                if u.path in ("/sos/watch", "/sos/watch/update", "/sos/watch/checkin"):
                    action = {"/sos/watch": "arm", "/sos/watch/update": "update",
                              "/sos/watch/checkin": "checkin"}[u.path]
                    return self._send(*app.do_watch(action, body, self.headers.get("X-SafeTrip-Secret")))
                return self._send(404, {"error": "not found"})
            except json.JSONDecodeError as exc:
                return self._send(400, {"error": f"invalid JSON: {exc}"})
            except Exception as exc:
                return self._send(500, {"error": str(exc)})

        def log_message(self, fmt, *args):  # quieter console
            pass

    return Handler


def serve(ds: Dataset, host: str = "127.0.0.1", port: int = 8765, watch_file: str | None = None):
    from .data import ROOT
    wf = watch_file or os.environ.get("SAFETRIP_WATCH_FILE") or str(ROOT / "build" / "sos_watches.json")
    app = App(ds, watches=WatchStore(wf))
    start_watch_thread(app.watches, app.telegram)
    httpd = ThreadingHTTPServer((host, port), make_handler(app))
    print(f"SafeTrip local engine on http://{host}:{port}  (Ctrl+C to stop)")
    print(f"Dataset: {ds.data_dir}  ({len(ds.graph.edges)} edges, {len(ds.places)} places)")
    print(f"Telegram relay: {app.telegram.mode or 'not configured (set SAFETRIP_TG_TOKEN and SAFETRIP_TG_CHAT)'}")
    print(f"SOS watches: {wf}")
    if host == "0.0.0.0":
        import socket
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(("10.255.255.255", 1))
            print(f"Phone on the same Wi-Fi: http://{s.getsockname()[0]}:{port}")
            s.close()
        except OSError:
            pass
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
