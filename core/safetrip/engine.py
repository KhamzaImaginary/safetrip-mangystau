"""Risk engine: `safetrip assess` (brief sections 4.1-4.7, plan section 5).

Everything here is deterministic code. Thresholds are compared on raw floats
BEFORE rounding; "strictly greater/less" comparisons treat values within 1e-9
of the threshold as equal, so exact-threshold cases never trigger.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta

from . import mitigations as mit
from . import texts
from .data import Dataset
from .fmt import ceil_int, iso, km, minutes, num, parse_dt
from .graph import Edge
from .sun import night_windows_around

FACTOR_CODES = ["fuel_gap", "no_coverage_long", "sor_wet", "after_sunset", "heat_water",
                "single_vehicle_offroad", "vehicle_mismatch", "long_drive", "wind_dust",
                "cliff_camp", "permit_required", "sacred_site_rules"]

# Thresholds (brief 4.5). Change here only.
FUEL_SHARE = 0.80
NO_COVERAGE_KM = 100.0
NO_COVERAGE_MIN = 120.0
SOR_RAIN_MM = 5.0
HEAT_C = 38.0
WATER_L_PER_PERSON_DAY = 5.0
LONG_DRIVE_MIN = 480.0
GUST_M_S = 15.0
CLIFF_M = 30.0
LONG_DRIVE_SEGMENT_ID = "day"      # brief 4.7: long_drive is keyed by the 'day' area + day number

RED_ALONE = {"fuel_gap", "sor_wet", "vehicle_mismatch"}
RED_PAIR = {"no_coverage_long", "single_vehicle_offroad"}
FOUR_WD = {"4WD", "AWD", "4X4"}
NIGHT_POINT_TYPES = {"settlement", "overnight"}
_EPS = 1e-9


def gt(x: float, t: float) -> bool:
    return x > t + _EPS


def lt(x: float, t: float) -> bool:
    return x < t - _EPS


def is_4wd(drive) -> bool:
    return str(drive or "").strip().upper().replace(" ", "") in FOUR_WD


@dataclass
class Leg:
    day: int
    day_index: int
    seg_id: str
    edge: Edge
    depart: datetime
    arrive: datetime


# ---------------------------------------------------------------- helpers
def eta(ds: Dataset, src: str, dst: str, depart: datetime, stops: dict[str, float] | None = None):
    """Route src->dst departing at `depart`. Returns dict or None if unreachable.
    Shared by assess and the assistant ('will I make it before sunset?')."""
    path = ds.graph.shortest_path(src, dst)
    if path is None:
        return None
    t, drive = depart, 0.0
    for e in path:
        t += timedelta(minutes=e.drive_min)
        drive += e.drive_min
        if stops and e.dst in stops and e.dst != dst:
            t += timedelta(minutes=stops[e.dst])
    return {"edges": [e.id for e in path], "distance_km_raw": sum(e.length_km for e in path),
            "drive_min_raw": drive, "depart": depart, "arrive": t}


def _weather(trip: dict, day: dict, seg_id: str, edge_id: str, key: str):
    sw = day.get("segment_weather") or {}
    for src in (sw.get(edge_id), sw.get(seg_id), day.get("weather"), trip.get("weather")):
        if src and src.get(key) is not None:
            return float(src[key])
    return None


def _windows_for(ds: Dataset, trip: dict, day: dict, node: str, arrive: datetime):
    """(windows, method) for a point, or (None, None) when neither input windows
    nor coordinates are available."""
    given = [w for w in (day.get("night_windows") or []) + (trip.get("night_windows") or [])
             if w.get("node") == node]
    if given:
        return [(parse_dt(w["sunset_at"]), parse_dt(w["next_sunrise_at"])) for w in given], "input"
    c = ds.node_coords(node)
    if c is None:
        return None, None
    return night_windows_around(arrive, c[0], c[1]), "astronomical"


def _place_for(ds: Dataset, ident: str) -> dict | None:
    if ident in ds.places:
        return ds.places[ident]
    hits = ds.place_by_node(ident)
    return hits[0] if hits else None


# ---------------------------------------------------------------- main
def assess(trip: dict, ds: Dataset) -> tuple[dict, list[dict]]:
    """Return (result for assess.jsonl, calc records for citations)."""
    tid = str(trip.get("trip_id") or "?")
    missing: list[str] = []

    def need(value, name):
        if value is None or value == "":
            missing.append(name)
        return value

    need(trip.get("trip_id"), "trip_id")
    days = trip.get("days")
    if not isinstance(days, list) or not days:
        missing.append("days")
        days = []
    veh = trip.get("vehicle") or {}
    drive = need(veh.get("drive"), "vehicle.drive")
    full_range = need(veh.get("full_range_km"), "vehicle.full_range_km")
    frac = need(veh.get("fuel_fraction"), "vehicle.fuel_fraction")
    vehicles = need(trip.get("vehicles"), "vehicles")
    people = need(trip.get("people"), "people")
    water = need(trip.get("water_l"), "water_l")
    if people is not None and people <= 0:
        missing.append("people (must be >= 1)")

    # ---- routes per day
    plan = []
    graph_nodes = ds.graph.nodes
    for i, d in enumerate(days):
        dn = int(d.get("day", i + 1))
        start = None
        if not d.get("start_at"):
            missing.append(f"days[{i}].start_at")
        else:
            try:
                start = parse_dt(d["start_at"])
            except ValueError:
                missing.append(f"days[{i}].start_at (invalid time)")
        nodes = d.get("nodes") or []
        if not nodes:
            missing.append(f"days[{i}].nodes")
        segs = []
        for n in nodes:
            if n not in graph_nodes and f"node {n} (not in graph)" not in missing:
                missing.append(f"node {n} (not in graph)")
        for u, v in zip(nodes, nodes[1:]):
            path = ds.graph.shortest_path(u, v) if u in graph_nodes and v in graph_nodes else []
            if path is None:
                missing.append(f"route {u}->{v} (no path in graph)")
                path = []
            segs.append((f"{u}-{v}", u, v, path))
        plan.append((i, dn, d, start, nodes, segs))

    if missing:
        return _insufficient(tid, missing), []

    # ---- timeline
    legs: list[Leg] = []
    day_drive: dict[int, float] = {}
    arrivals: list[tuple[int, int, str, datetime]] = []   # (day, day_index, node, time) first arrival per day
    seg_rows, calc_days = [], []
    for i, dn, d, start, nodes, segs in plan:
        stops = {s["node"]: float(s.get("duration_min", 0)) for s in (d.get("stops") or [])}
        stopped, seen = set(), {nodes[0]} if nodes else set()
        t, drive_total = start, 0.0
        calc_segs = []
        for seg_id, u, v, path in segs:
            seg_start, seg_km, seg_min = t, 0.0, 0.0
            for e in path:
                dep = t
                t = t + timedelta(minutes=e.drive_min)
                legs.append(Leg(dn, i, seg_id, e, dep, t))
                drive_total += e.drive_min
                seg_km += e.length_km
                seg_min += e.drive_min
                if e.dst not in seen:
                    seen.add(e.dst)
                    arrivals.append((dn, i, e.dst, t))
                if e.dst in stops and e.dst not in stopped:
                    stopped.add(e.dst)
                    t = t + timedelta(minutes=stops[e.dst])
            seg_rows.append({"id": seg_id, "distance_km": km(seg_km), "drive_min": minutes(seg_min)})
            calc_segs.append({"id": seg_id, "edges": [e.id for e in path], "distance_km": km(seg_km),
                              "drive_min": minutes(seg_min), "depart_at": iso(seg_start), "arrive_at": iso(t)})
        day_drive[dn] = drive_total
        calc_days.append({"day": dn, "start_at": iso(start), "drive_min": minutes(drive_total),
                          "segments": calc_segs})

    # ---- required weather values (only where a rule needs them)
    day_by_index = {i: d for i, dn, d, *_ in plan}
    for leg in legs:
        d = day_by_index[leg.day_index]
        if _weather(trip, d, leg.seg_id, leg.edge.id, "temp_c") is None:
            missing.append(f"weather.temp_c (day {leg.day})")
        if leg.edge.sor and _weather(trip, d, leg.seg_id, leg.edge.id, "rain_72h_mm") is None:
            missing.append(f"weather.rain_72h_mm (edge {leg.edge.id}, day {leg.day})")
        if leg.edge.open_terrain and _weather(trip, d, leg.seg_id, leg.edge.id, "gust_m_s") is None:
            missing.append(f"weather.gust_m_s (edge {leg.edge.id}, day {leg.day})")
    missing = list(dict.fromkeys(missing))
    if missing:
        return _insufficient(tid, missing), []

    found: dict[tuple, dict] = {}
    order = [0]

    def add(code, seg, day, evidence, ctx=None):
        key = (code, seg, day)
        if key not in found:                       # same code, same place, same day -> once
            order[0] += 1
            found[key] = {"code": code, "segment": seg, "day": day, "evidence": evidence,
                          "_ctx": ctx or {}, "_order": order[0]}

    n_days = len(plan)
    full_range, frac = float(full_range), float(frac)
    single = int(vehicles) == 1

    # ---- per-edge rules
    zones = trip.get("permit_zones") or []
    for leg in legs:
        e, d = leg.edge, day_by_index[leg.day_index]
        if e.sor:
            rain = _weather(trip, d, leg.seg_id, e.id, "rain_72h_mm")
            if gt(rain, SOR_RAIN_MM):
                add("sor_wet", e.id, leg.day, {"rain_72h_mm": num(rain)})
        if single and e.is_offroad and e.no_coverage:
            add("single_vehicle_offroad", e.id, leg.day, {"vehicles": 1})
        if e.requires_4wd and not is_4wd(drive):
            add("vehicle_mismatch", e.id, leg.day, {"drive": str(drive)})
        if e.open_terrain:
            gust = _weather(trip, d, leg.seg_id, e.id, "gust_m_s")
            if gt(gust, GUST_M_S):
                add("wind_dust", e.id, leg.day, {"gust_m_s": num(gust)})
        hit_zones = []
        if e.restricted:
            hit_zones.append(e.zone or e.id)
        for z in zones:
            if e.id in (z.get("edges") or []) or e.src in (z.get("nodes") or []) or e.dst in (z.get("nodes") or []):
                hit_zones.append(z["id"])
        for zid in hit_zones:
            add("permit_required", zid, leg.day, {"zone": zid}, {"zone": zid})

    # ---- fuel intervals (brief 4.3)
    fuel_nodes = set()
    for ident in trip.get("fuel_available") or []:
        p = ds.places.get(ident)
        fuel_nodes.add(p["node"] if p and p.get("node") else ident)
    calc_fuel = []
    if legs:
        rng, L, start_node, first = full_range * frac, 0.0, legs[0].edge.src, True
        for idx, leg in enumerate(legs):
            L += leg.edge.length_km
            at, last = leg.edge.dst, idx == len(legs) - 1
            if at in fuel_nodes or last:
                iid = f"{start_node}-{at}"
                calc_fuel.append({"interval": iid, "day": leg.day, "distance_km": km(L),
                                  "available_range_km": km(rng), "threshold_km": km(FUEL_SHARE * rng)})
                if gt(L, FUEL_SHARE * rng):
                    short = L - FUEL_SHARE * full_range
                    add("fuel_gap", iid, leg.day,
                        {"distance_km": km(L), "available_range_km": km(rng)},
                        {"starts_at_trip_start": first, "ends_at_finish": last,
                         "fixable_by_full_tank": not gt(L, FUEL_SHARE * full_range),
                         "shortfall_km": max(1, ceil_int(short)) if short > 0 else 0})
                rng, L, start_node, first = full_range, 0.0, at, False

    # ---- no-coverage runs (brief 4.3)
    run: list[Leg] = []

    def close_run():
        if not run:
            return
        rkm = sum(x.edge.length_km for x in run)
        rmin = sum(x.edge.drive_min for x in run)
        if gt(rkm, NO_COVERAGE_KM) or gt(rmin, NO_COVERAGE_MIN):
            add("no_coverage_long", f"{run[0].edge.src}-{run[-1].edge.dst}", run[-1].day,
                {"distance_km": km(rkm), "drive_min": minutes(rmin)})
        run.clear()

    for leg in legs:
        if leg.edge.no_coverage and (not run or run[-1].edge.dst == leg.edge.src):
            run.append(leg)
        else:
            close_run()
            if leg.edge.no_coverage:
                run.append(leg)
    close_run()

    # ---- arrivals after sunset (brief 4.2)
    # Checked points: the day's planned points (where the group actually arrives), points with
    # explicit night windows, and points the trip marks as settlement/overnight. Settlements the
    # route merely passes through are NOT arrivals (on a real road graph that would flag every
    # village crossed before dawn).
    night_nodes = {n for n, typ in (trip.get("point_types") or {}).items() if typ in NIGHT_POINT_TYPES}
    calc_sun = []
    for dn, di, node, arr in arrivals:
        d = day_by_index[di]
        windowed = any(w.get("node") == node for w in (d.get("night_windows") or []) + (trip.get("night_windows") or []))
        planned = node in {_resolve(ds, x) for x in (d.get("nodes") or [])}
        if node not in night_nodes and not windowed and not planned:
            continue
        wins, method = _windows_for(ds, trip, d, node, arr)
        if wins is None and planned and node not in night_nodes and not windowed:
            continue  # a planned point without coordinates: cannot be checked, not required by the brief
        if wins is None:
            missing.append(f"days[{di}].night_windows for {node} (or coordinates of {node})")
            continue
        hit = next(((s, r) for s, r in wins if s < arr < r), None)     # strictly inside
        calc_sun.append({"node": node, "day": dn, "arrival_at": iso(arr), "method": method,
                         "windows": [[iso(s), iso(r)] for s, r in wins], "after_sunset": hit is not None})
        if hit:
            add("after_sunset", node, dn,
                {"arrival_at": iso(arr), "sunset_at": iso(hit[0]), "next_sunrise_at": iso(hit[1])},
                {"late_min": max(1, ceil_int((arr - hit[0]).total_seconds() / 60)), "method": method})

    # ---- heat & water (per required-node segment)
    wpp = float(water) / (int(people) * n_days)
    seg_temp: dict[tuple, float] = {}
    for leg in legs:
        t = _weather(trip, day_by_index[leg.day_index], leg.seg_id, leg.edge.id, "temp_c")
        k = (leg.seg_id, leg.day)
        seg_temp[k] = max(seg_temp.get(k, t), t)
    for (seg_id, dn), t in seg_temp.items():
        if gt(t, HEAT_C) and lt(wpp, WATER_L_PER_PERSON_DAY):
            need_l = ceil_int(WATER_L_PER_PERSON_DAY * int(people) * n_days - float(water))
            add("heat_water", seg_id, dn, {"temp_c": num(t), "water_l_per_person_day": num(wpp)},
                {"need_l": max(1, need_l)})

    # ---- long drive
    for dn, total in day_drive.items():
        if gt(total, LONG_DRIVE_MIN):
            add("long_drive", LONG_DRIVE_SEGMENT_ID, dn, {"drive_min": minutes(total)})

    # ---- camps near cliffs
    for ci, camp in enumerate(trip.get("camps") or []):
        dist = camp.get("cliff_distance_m")
        if dist is None:
            c = camp.get("coordinates") or (ds.node_coords(camp["node"]) if camp.get("node") else None)
            dist = ds.cliffs.distance_m(c[0], c[1]) if c else None
        if dist is None:
            missing.append(f"camps[{ci}].cliff_distance_m (or coordinates + geo/cliffs.geojson)")
            continue
        if lt(float(dist), CLIFF_M):
            add("cliff_camp", str(camp["id"]), int(camp["day"]), {"cliff_distance_m": num(float(dist))},
                {"camp": str(camp["id"])})

    # ---- sacred sites
    sacred: dict[str, str] = {}                     # node -> localisation id
    for ident in trip.get("sacred_points") or []:
        p = _place_for(ds, ident)
        node = p["node"] if p and p.get("node") else ident
        sacred[node] = p["id"] if p else ident
    for p in ds.places.values():
        if p.get("type") == "sacred" and p.get("node"):
            sacred.setdefault(p["node"], p["id"])
    if sacred:
        visited = []
        for i, dn, d, start, nodes, segs in plan:
            if nodes:
                visited.append((dn, nodes[0]))
        visited += [(leg.day, leg.edge.dst) for leg in legs]
        for dn, node in visited:
            if node in sacred:
                pid = sacred[node]
                p = ds.places.get(pid)
                fields = (p or {}).get("fields", {})
                rules = {k: v for k, v in (fields.get("rules") or {}).items() if k in texts.LANGS}
                names = {lang: (p["names"].get(lang) or [pid])[0] for lang in texts.LANGS} if p else {}
                ev = {"place": pid}
                if rules:
                    ev["rules_ref"] = f"kb:place:{pid}#rules"
                add("sacred_site_rules", pid, dn, ev, {"place": pid, "rules": rules, "names": names})

    missing = list(dict.fromkeys(missing))
    if missing:
        return _insufficient(tid, missing), []

    # ---- level, mitigations, summaries
    factors = sorted(found.values(), key=lambda f: (f["day"], f["_order"]))
    codes = {f["code"] for f in factors}
    if codes & RED_ALONE or RED_PAIR <= codes:
        risk = "red"
    elif codes - {"sacred_site_rules"}:
        risk = "yellow"
    else:
        risk = "green"

    chosen = mit.select(factors, ds.mitigations)
    summaries = {}
    for lang in texts.LANGS:
        parts = list(dict.fromkeys(texts.factor_sentence(f, lang) for f in factors))
        parts += list(dict.fromkeys(m["text"][lang] for m in chosen))
        summaries[f"summary_{lang}"] = " ".join(parts) if parts else texts.GREEN[lang]

    result = {
        "trip_id": tid,
        "risk": risk,
        "segments": seg_rows,
        "factors": [{k: f[k] for k in ("code", "segment", "day", "evidence")} for f in factors],
        "mitigations": [{"code": m["code"], **({"param": m["param"]} if m["param"] else {})} for m in chosen],
        **summaries,
    }
    calc = [
        {"ref": f"calc:{tid}#route", "days": calc_days},
        {"ref": f"calc:{tid}#fuel", "full_range_km": km(full_range), "fuel_fraction": frac,
         "fuel_available": sorted(fuel_nodes), "intervals": calc_fuel},
        {"ref": f"calc:{tid}#water", "water_l": num(float(water)), "people": int(people), "days": n_days,
         "l_per_person_day": num(wpp)},
        {"ref": f"calc:{tid}#sun", "checks": calc_sun},
    ]
    calc += [{"ref": f"calc:{tid}#factor:{f['code']}:{f['segment']}:{f['day']}", **f["evidence"]} for f in factors]
    return result, calc


def _resolve(ds, ident: str) -> str:
    """A trip point may be a graph node id or a KB place id with a node."""
    p = ds.places.get(ident)
    return p["node"] if p and p.get("node") else ident


def _insufficient(tid: str, missing: list[str]) -> dict:
    missing = list(dict.fromkeys(missing))
    return {"trip_id": tid, "risk": "insufficient_data", "missing": missing, "segments": [],
            "factors": [], "mitigations": [], **texts.insufficient(missing)}
