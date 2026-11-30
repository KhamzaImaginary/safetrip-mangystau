"""`safetrip` command line (brief section 5).

  safetrip assess --trips trips.jsonl [--graph roads.geojson] --out assess.jsonl
  safetrip ask    --questions qa.jsonl [--graph roads.geojson] --out answers.jsonl
  safetrip ref    <citation> [--calc answers.calc.jsonl]
  safetrip sos    --trip-id T-001 --node A --water-left 6 --description "..."
  safetrip check  | build-db | manifest | serve
  safetrip import-osm kazakhstan-latest.osm.pbf --out data_mangystau [--bbox W,S,E,N]
  safetrip telegram-chat-id | telegram-test     (setup helpers; need internet)

All commands except the telegram ones work fully offline. Data comes from --data-dir (default: ./data or
$SAFETRIP_DATA); --graph replaces only the road graph, as the brief requires.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path

from . import __version__
from .data import load_dataset, read_jsonl, validate, write_jsonl


def _calc_path(out: str) -> Path:
    p = Path(out)
    return p.with_name(p.stem + ".calc.jsonl")


def _dataset(args, trips=None):
    return load_dataset(args.data_dir, args.graph, trips)


def cmd_assess(args) -> int:
    from .engine import assess
    t0 = time.perf_counter()
    ds = _dataset(args)
    results, calc = [], []
    for trip in read_jsonl(args.trips):
        for err in validate(trip, "trip"):
            print(f"[warn] {trip.get('trip_id')}: schema: {err}", file=sys.stderr)
        try:
            r, c = assess(trip, ds)
        except Exception as exc:        # one bad record must not stop the batch: one result per input ID
            r, c = {"trip_id": trip.get("trip_id"), "risk": "insufficient_data", "missing": [f"error: {exc}"],
                    "segments": [], "factors": [], "mitigations": [], "summary_ru": "", "summary_kk": "",
                    "summary_en": ""}, []
        results.append(r)
        calc += c
    write_jsonl(args.out, results)
    write_jsonl(_calc_path(args.out), calc)
    dt = time.perf_counter() - t0
    print(f"assess: {len(results)} trips -> {args.out} ({dt / max(1, len(results)):.3f} s/trip)", file=sys.stderr)
    return 0


def cmd_ask(args) -> int:
    from .assistant import Assistant
    t0 = time.perf_counter()
    ds = _dataset(args, args.trips)
    assistant = Assistant(ds)
    answers, calc = [], []
    for q in read_jsonl(args.questions):
        out, c = assistant.ask(q)
        if not args.verbose:
            out = {k: out[k] for k in ("qid", "answer", "citations", "abstained")}
        answers.append(out)
        calc += c
    write_jsonl(args.out, answers)
    write_jsonl(_calc_path(args.out), calc)
    dt = time.perf_counter() - t0
    print(f"ask: {len(answers)} questions -> {args.out} ({dt / max(1, len(answers)):.3f} s/question)",
          file=sys.stderr)
    return 0


def cmd_ref(args) -> int:
    from .assistant.answer import resolve_ref
    ds = _dataset(args)
    calc = []
    for p in args.calc or []:
        calc += read_jsonl(p)
    found = resolve_ref(args.citation, ds, calc)
    if found is None:
        print(f"unknown citation: {args.citation}", file=sys.stderr)
        return 1
    print(json.dumps(found, ensure_ascii=False, indent=2))
    return 0


def cmd_sos(args) -> int:
    from .server import App
    app = App(_dataset(args))
    body = {k: v for k, v in {
        "trip_id": args.trip_id, "node": args.node, "lon": args.lon, "lat": args.lat,
        "approx": args.lon is None, "water_left_l": args.water_left, "description": args.description,
        "return_by": args.return_by, "people": args.people, "vehicles": args.vehicles, "drive": args.drive,
    }.items() if v is not None}
    r = app.do_sos(body)
    print(json.dumps(r, ensure_ascii=False, indent=2))
    if r["status"] != "prepared":
        return 2
    if args.send_telegram:
        from .telegram import TelegramError, send_sos
        details = {"trip": args.trip_id, "return_by": args.return_by, "water_left_l": args.water_left}
        try:
            sent = send_sos(app.telegram, r["text"], details=details, lat=args.lat, lon=args.lon)
        except TelegramError as exc:
            print(f"Telegram: NOT sent - {exc}", file=sys.stderr)
            return 3
        print(f"Telegram: sent ({sent['mode']}, message {sent['message_id']}, location {sent['location_sent']})")
    return 0


def cmd_telegram_test(args) -> int:
    from .telegram import TelegramConfig, TelegramError, send_sos
    cfg = TelegramConfig.from_env()
    text = args.text or "TEST SafeTrip Mangystau: Telegram channel works. This is not an emergency."
    try:
        r = send_sos(cfg, text, details={"type": "test"}, lat=args.lat, lon=args.lon)
    except TelegramError as exc:
        print(f"NOT sent: {exc}", file=sys.stderr)
        return 3
    print(json.dumps(r, ensure_ascii=False))
    return 0


def cmd_telegram_chat_id(args) -> int:
    from .telegram import TelegramError, chat_ids
    token = args.token or os.environ.get("SAFETRIP_TG_TOKEN")
    if not token:
        print("set SAFETRIP_TG_TOKEN or pass --token", file=sys.stderr)
        return 2
    try:
        chats = chat_ids(token)
    except TelegramError as exc:
        print(f"failed: {exc}", file=sys.stderr)
        return 3
    if not chats:
        print("No chats yet: add the bot to your group, send any message there, then run this again.")
        return 1
    for c in chats:
        print(f"{c['chat_id']}\t{c['type']}\t{c['title']}")
    return 0


def cmd_check(args) -> int:
    from .engine import FACTOR_CODES
    from .mitigations import coverage_gaps
    ds = _dataset(args)
    problems = []
    for pid, p in ds.places.items():
        problems += [f"place {pid}: {e}" for e in validate(p, "place")]
        if not p.get("source") or not p.get("source_date"):
            problems.append(f"place {pid}: source and source_date are required")
    for tid, t in ds.trips.items():
        problems += [f"trip {tid}: {e}" for e in validate(t, "trip")]
    gaps = coverage_gaps(ds.mitigations, FACTOR_CODES)
    problems += [f"mitigations.csv: no mitigation for factor {c}" for c in gaps]
    print(f"places={len(ds.places)} edges={len(ds.graph.edges)} nodes={len(ds.graph.nodes)} "
          f"mitigations={len(ds.mitigations)} trips={len(ds.trips)}")
    for p in problems:
        print("PROBLEM:", p)
    print("OK" if not problems else f"{len(problems)} problem(s)")
    return 0 if not problems else 1


def cmd_build_db(args) -> int:
    from .db import build_file
    out = build_file(_dataset(args), args.out)
    print(f"wrote {out} ({out.stat().st_size} bytes)")
    return 0


def cmd_manifest(args) -> int:
    from .package import manifest
    print(json.dumps(manifest(_dataset(args)), ensure_ascii=False, indent=2))
    return 0


def cmd_import_osm(args) -> int:
    from .data import ROOT
    from .osm.importer import MANGYSTAU_BBOX, import_osm
    bbox = tuple(float(x) for x in args.bbox.split(",")) if args.bbox else MANGYSTAU_BBOX
    if len(bbox) != 4:
        print("--bbox needs four numbers: west,south,east,north", file=sys.stderr)
        return 2
    last = [-1]

    def progress(done, total):
        pct = int(100 * done / max(total, 1))
        if pct >= last[0] + 5:
            last[0] = pct
            print(f"  reading {Path(args.pbf).name}: {pct}%", file=sys.stderr, flush=True)

    t0 = time.time()
    tpl = Path(args.data_dir) if args.data_dir else ROOT / "data"
    stats = import_osm(args.pbf, args.out, bbox, template_dir=tpl, progress=progress)
    stats["seconds"] = round(time.time() - t0, 1)
    print(json.dumps(stats, ensure_ascii=False, indent=2))
    print(f"\nNext: python tasks.py serve --data {args.out}", file=sys.stderr)
    return 0


def cmd_serve(args) -> int:
    from .server import serve
    serve(_dataset(args), args.host, args.port)
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="safetrip", description="SafeTrip Mangystau offline engine")
    ap.add_argument("--version", action="version", version=__version__)
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--data-dir", help="dataset folder (default ./data or $SAFETRIP_DATA)")
    common.add_argument("--graph", help="road graph GeoJSON replacing <data-dir>/geo/roads.geojson")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("assess", parents=[common], help="risk check for trips")
    p.add_argument("--trips", required=True)
    p.add_argument("--out", required=True)
    p.set_defaults(fn=cmd_assess)

    p = sub.add_parser("ask", parents=[common], help="answer questions offline")
    p.add_argument("--questions", required=True)
    p.add_argument("--trips", nargs="*", help="trip files for question context (default: <data-dir>/trips_*.jsonl)")
    p.add_argument("--out", required=True)
    p.add_argument("--verbose", action="store_true", help="also output lang, intent and missing")
    p.set_defaults(fn=cmd_ask)

    p = sub.add_parser("ref", parents=[common], help="open a citation")
    p.add_argument("citation")
    p.add_argument("--calc", nargs="*", help="*.calc.jsonl files written by assess/ask")
    p.set_defaults(fn=cmd_ref)

    p = sub.add_parser("sos", parents=[common], help="compose an SOS text (sends only with --send-telegram)")
    p.add_argument("--trip-id")
    p.add_argument("--node", help="current graph node (approximate coordinates)")
    p.add_argument("--lon", type=float)
    p.add_argument("--lat", type=float)
    p.add_argument("--water-left", type=float)
    p.add_argument("--description")
    p.add_argument("--return-by", help="control time, ISO 8601 +05:00")
    p.add_argument("--people", type=int)
    p.add_argument("--vehicles", type=int)
    p.add_argument("--drive")
    p.add_argument("--send-telegram", action="store_true",
                   help="also deliver it to Telegram (needs internet and SAFETRIP_TG_* settings)")
    p.set_defaults(fn=cmd_sos)

    p = sub.add_parser("telegram-test", help="send a test message to the configured Telegram chat")
    p.add_argument("--text")
    p.add_argument("--lat", type=float)
    p.add_argument("--lon", type=float)
    p.set_defaults(fn=cmd_telegram_test)

    p = sub.add_parser("telegram-chat-id", help="list chat ids that wrote to the bot (setup helper)")
    p.add_argument("--token", help="bot token (default $SAFETRIP_TG_TOKEN)")
    p.set_defaults(fn=cmd_telegram_chat_id)

    p = sub.add_parser("check", parents=[common], help="validate the dataset")
    p.set_defaults(fn=cmd_check)
    p = sub.add_parser("build-db", parents=[common], help="build the SQLite database for the offline package")
    p.add_argument("--out", default="build/safetrip.db")
    p.set_defaults(fn=cmd_build_db)
    p = sub.add_parser("manifest", parents=[common], help="offline package manifest (sizes, SHA-256)")
    p.set_defaults(fn=cmd_manifest)
    p = sub.add_parser("import-osm", help="build a dataset (road graph + places) from an .osm.pbf file")
    p.add_argument("pbf", help="e.g. kazakhstan-latest.osm.pbf from download.geofabrik.de")
    p.add_argument("--out", default="data_mangystau", help="output dataset folder (default data_mangystau)")
    p.add_argument("--bbox", help="west,south,east,north in degrees (default: approximate Mangystau + margin)")
    p.add_argument("--data-dir", help="dataset to copy mitigations.csv from (default ./data)")
    p.set_defaults(fn=cmd_import_osm)

    p = sub.add_parser("serve", parents=[common], help="local JSON API for the mobile app")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8765)
    p.set_defaults(fn=cmd_serve)

    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == "__main__":
    sys.exit(main())
