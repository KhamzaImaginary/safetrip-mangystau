#!/usr/bin/env python3
"""Records the Python engine's answers so the phone app's Dart engine can be checked against them.

    python tools/export_engine_fixtures.py

Runs the Python tests for the brief's T-001, the Appendix A boundary cases, the engine rules and
navigation, records every `assess()` and `plan_route()` call (inputs + outputs), and writes
mobile/test/fixtures/engine_cases.json. mobile/test/core_engine_test.dart replays them: the Dart
engine must produce exactly the same result for every case.
"""
from __future__ import annotations

import copy
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "core"), str(ROOT / "core" / "tests")]

import pytest  # noqa: E402

import safetrip.engine as E  # noqa: E402
import safetrip.nav as N  # noqa: E402

TESTS = ["test_t001.py", "test_appendix_a.py", "test_engine_rules.py", "test_nav.py"]
MAX_EDGES = 400   # only small synthetic graphs go into the fixture file

datasets: list[dict] = []
ds_index: dict[str, int] = {}
assess_cases: list[dict] = []
route_cases: list[dict] = []
seen: set[str] = set()


def ser_ds(ds) -> int:
    d = {
        "edges": [{"id": e.id, "from": e.src, "to": e.dst, "length_km": e.length_km, "surface": e.surface,
                   "offroad": e.offroad, "requires_4wd": e.requires_4wd, "no_coverage": e.no_coverage,
                   "sor": e.sor, "open_terrain": e.open_terrain, "restricted": e.restricted, "zone": e.zone,
                   "coords": [list(c) for c in e.coords], "name": e.name, "highway": e.highway}
                  for e in ds.graph.edges.values()],
        "places": list(ds.places.values()),
        "mitigations": [{"code": m.code, "factor": m.factor, "param": m.param, "condition": m.condition,
                         "text": m.text} for m in ds.mitigations],
        "cliffs": [[list(p) for p in line] for line in ds.cliffs.lines],
    }
    key = json.dumps(d, sort_keys=True, ensure_ascii=False)
    if key not in ds_index:
        ds_index[key] = len(datasets)
        datasets.append(d)
    return ds_index[key]


def test_name() -> str:
    return os.environ.get("PYTEST_CURRENT_TEST", "?").split(" ")[0]


_assess, _plan = E.assess, N.plan_route


def assess(trip, ds):
    t = copy.deepcopy(trip)
    result, calc = _assess(trip, ds)
    if len(ds.graph.edges) <= MAX_EDGES:
        case = {"name": test_name(), "ds": ser_ds(ds), "trip": t, "expected": copy.deepcopy(result)}
        key = json.dumps([case["ds"], t], sort_keys=True, ensure_ascii=False, default=str)
        if key not in seen:
            seen.add(key)
            assess_cases.append(case)
    return result, calc


def plan_route(ds, points, drive="4WD"):
    result = _plan(ds, points, drive)
    if len(ds.graph.edges) <= MAX_EDGES:
        route_cases.append({"name": test_name(), "ds": ser_ds(ds), "points": copy.deepcopy(points), "drive": drive,
                            "expected": {k: result[k] for k in ("distance_km", "drive_min", "edges", "snapped",
                                                                "legs", "surfaces_km")}
                            | {"steps": [{k: s[k] for k in ("type", "modifier", "distance_km", "road", "surface",
                                                           "instruction")} for s in result["steps"]]}})
    return result


E.assess, N.plan_route = assess, plan_route


def main() -> int:
    code = pytest.main(["-q", "-p", "no:cacheprovider", *[str(ROOT / "core" / "tests" / t) for t in TESTS]])
    if code != 0:
        print("python tests failed - fixtures not written", file=sys.stderr)
        return int(code)
    out = ROOT / "mobile" / "test" / "fixtures" / "engine_cases.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"datasets": datasets, "assess": assess_cases, "route": route_cases},
                              ensure_ascii=False, indent=0), encoding="utf-8")
    print(f"{out}: {len(datasets)} datasets, {len(assess_cases)} assess cases, {len(route_cases)} route cases")
    return 0


if __name__ == "__main__":
    sys.exit(main())
