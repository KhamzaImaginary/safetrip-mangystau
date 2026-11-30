"""Build a SafeTrip dataset (plan section 4 formats) from an OpenStreetMap extract.

    safetrip import-osm kazakhstan-latest.osm.pbf --out data_mangystau

writes
    <out>/geo/roads.geojson          directed road graph (engine input, brief 4.1 format)
    <out>/geo/roads_display.geojson  one line per road piece, simplified (for drawing the map)
    <out>/kb/places.jsonl            settlements, fuel, water, sights, sacred sites (KB)
    <out>/kb/synonyms.json           empty (the team fills it)
    <out>/mitigations.csv            copied from the training dataset
    <out>/ATTRIBUTION.md             ODbL attribution and what was inferred

The training fixture in data/ (T-001) is never touched.

Everything derived from OSM tags is a HEURISTIC and is marked as such:
surface classes are inferred where OSM has no `surface` tag (surface_source =
"inferred"), mobile coverage (no_coverage) and wet-sor flags are NOT in OSM and
stay false, and fuel/water presence is "mapped in OSM", not "verified".
"""
from __future__ import annotations

import json
import math
import shutil
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

from ..sos import to_latin
from .areas import area_kind, build_areas
from .geom import ring_area, simplify  # noqa: F401  (simplify re-exported)
from .pbf import Extract, read_extract

# Approximate Mangystau region extent with a margin (west, south, east, north).
# NOT an official boundary: check it against the region outline and adjust with --bbox.
MANGYSTAU_BBOX = (50.0, 41.0, 56.2, 46.2)

CAR_HIGHWAYS = {
    "motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
    "secondary", "secondary_link", "tertiary", "tertiary_link", "unclassified",
    "residential", "living_street", "road", "track",
}
MAJOR = {"motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
         "secondary", "secondary_link"}
NO_ACCESS = {"no", "private"}

PAVED = {"asphalt", "paved", "concrete", "concrete:plates", "concrete:lanes", "paving_stones", "sett",
         "chipseal", "metal", "bricks"}
GRADER = {"compacted", "fine_gravel", "gravel", "pebblestone", "shells"}
DIRT = {"dirt", "earth", "ground", "mud", "clay", "grass", "unpaved", "salt", "dirt/sand", "rock"}
OFFROAD_SURF = {"sand"}

SETTLEMENT_PLACES = {"city", "town", "village", "hamlet"}
WATER_TAGS = {("amenity", "drinking_water"), ("natural", "spring"), ("man_made", "water_well"),
              ("man_made", "water_tap")}
SACRED_TAGS = {("amenity", "place_of_worship"), ("historic", "tomb")}
SIGHT_TAGS = {("tourism", "attraction"), ("tourism", "viewpoint"), ("historic", "archaeological_site"),
              ("historic", "memorial"), ("historic", "monument"), ("historic", "ruins"),
              ("natural", "cave_entrance")}
CAMP_TAGS = {("tourism", "camp_site"), ("tourism", "guest_house"), ("tourism", "hotel")}
SNAP_KM = {"settlement": 5.0, "overnight": 3.0}
SNAP_DEFAULT_KM = 2.0
MIN_EDGE_KM = 0.000001  # 1 mm


# ------------------------------------------------------------------ filters
def is_road(tags: dict) -> bool:
    if tags.get("highway") not in CAR_HIGHWAYS or tags.get("area") == "yes":
        return False
    return not any(tags.get(k) in NO_ACCESS for k in ("access", "motor_vehicle", "motorcar", "vehicle"))


def poi_type(tags: dict) -> str | None:
    pairs = set(tags.items())
    if tags.get("place") in SETTLEMENT_PLACES and tags.get("name"):
        return "settlement"
    if ("amenity", "fuel") in pairs:
        return "fuel"
    if pairs & WATER_TAGS:
        return "water"
    if pairs & SACRED_TAGS and tags.get("name"):
        return "sacred"
    if pairs & CAMP_TAGS and tags.get("name"):
        return "overnight"
    if pairs & SIGHT_TAGS and tags.get("name"):
        return "sight"
    return None


def classify_surface(tags: dict) -> tuple[str, bool, str]:
    """(surface class, requires_4wd, source) from OSM tags. Plan 5.1 classes."""
    hw = tags.get("highway", "")
    surf = (tags.get("surface") or "").lower()
    source = "osm"
    if surf in PAVED:
        cls = "asphalt"
    elif surf in GRADER:
        cls = "grader"
    elif surf in OFFROAD_SURF:
        cls = "offroad"
    elif surf in DIRT:
        cls = "dirt"
    else:
        source = "inferred"
        if hw == "track":
            grade = tags.get("tracktype", "")
            cls = {"grade1": "grader", "grade2": "dirt", "grade3": "dirt",
                   "grade4": "offroad", "grade5": "offroad"}.get(grade, "dirt")
        elif hw in MAJOR:
            cls = "asphalt"
        else:
            cls = "grader"
    smooth = tags.get("smoothness", "")
    if smooth in ("very_horrible", "impassable"):
        cls, source = "offroad", "osm"
    elif smooth in ("very_bad", "horrible") and cls in ("asphalt", "grader"):
        cls, source = "dirt", "osm"
    four = (cls == "offroad" or smooth in ("very_bad", "horrible", "very_horrible")
            or tags.get("4wd_only") in ("yes", "recommended")
            or tags.get("tracktype") in ("grade4", "grade5"))
    return cls, four, source


# ------------------------------------------------------------------ geometry
def haversine_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    lon1, lat1, lon2, lat2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return 2 * 6371.0088 * math.asin(min(1.0, math.sqrt(h)))




# ------------------------------------------------------------------ graph
def build_graph(ex: Extract) -> tuple[list[dict], list[dict], dict]:
    """Directed edges (GeoJSON features), display features, stats.

    Ways are split at junctions (nodes shared by 2+ road ways) and at their
    ends; two-way roads become two directed edges `w<way>.<k>` and `...r`.
    Only the largest connected network is kept, so every listed node is
    reachable from every other (small disconnected bits only cause
    "no route" errors).
    """
    pieces_of_ways = []
    use = defaultdict(int)
    for w in ex.ways:
        run: list[tuple[int, tuple[float, float]]] = []
        runs = []
        for r in w.refs:
            c = ex.coord(r)
            if c is None:
                if len(run) > 1:
                    runs.append(run)
                run = []
            else:
                run.append((r, c))
        if len(run) > 1:
            runs.append(run)
        for run in runs:
            for r, _ in run:
                use[r] += 1
            use[run[0][0]] += 1   # ends are always split points
            use[run[-1][0]] += 1
        pieces_of_ways.append((w, runs))

    pieces = []  # (way, k, [node ids], [coords])
    for w, runs in pieces_of_ways:
        k = 0
        for run in runs:
            cur_ids, cur_pts = [run[0][0]], [run[0][1]]
            for r, c in run[1:]:
                cur_ids.append(r)
                cur_pts.append(c)
                if use[r] > 1:
                    if cur_ids[0] != cur_ids[-1]:
                        pieces.append((w, k, cur_ids, cur_pts))
                        k += 1
                    cur_ids, cur_pts = [r], [c]

    # largest connected component (undirected)
    parent: dict[int, int] = {}

    def find(x):
        parent.setdefault(x, x)
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for _, _, ids, _ in pieces:
        a, b = find(ids[0]), find(ids[-1])
        if a != b:
            parent[a] = b
    sizes = defaultdict(int)
    for _, _, ids, _ in pieces:
        sizes[find(ids[0])] += 1
    main = max(sizes, key=sizes.get) if sizes else None

    edges, display = [], []
    dropped = 0
    for w, k, ids, pts in pieces:
        if find(ids[0]) != main:
            dropped += 1
            continue
        # Very short connector pieces (OSM nodes a few cm apart, or duplicated nodes) must stay:
        # dropping them can cut the network in two. The engine needs length_km > 0, so lengths are
        # kept to the millimetre and never below MIN_EDGE_KM.
        length = max(round(sum(haversine_km(a, b) for a, b in zip(pts, pts[1:])), 6), MIN_EDGE_KM)
        cls, four, src = classify_surface(w.tags)
        hw = w.tags.get("highway", "")
        props = {
            "surface": cls, "offroad": cls == "offroad", "requires_4wd": four,
            "no_coverage": False, "sor": False,
            "open_terrain": hw == "track" or cls in ("dirt", "offroad"),
            "restricted": False,
            "highway": hw, "surface_source": src, "osm_way": w.id,
        }
        if w.tags.get("name"):
            props["name"] = w.tags["name"]
        coords = [[round(x, 6), round(y, 6)] for x, y in pts]
        a, b = f"n{ids[0]}", f"n{ids[-1]}"
        oneway = w.tags.get("oneway", "no")
        fwd, rev = oneway != "-1", oneway not in ("yes", "1", "true")
        base = f"w{w.id}.{k}"
        if fwd:
            edges.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": coords},
                          "properties": {"id": base, "from": a, "to": b, "length_km": length, **props}})
        if rev:
            edges.append({"type": "Feature", "geometry": {"type": "LineString", "coordinates": coords[::-1]},
                          "properties": {"id": base + "r", "from": b, "to": a, "length_km": length,
                                         **props}})
        kind = "major" if hw in MAJOR else ("track" if hw == "track" else "minor")
        display.append({"type": "Feature",
                        "geometry": {"type": "LineString",
                                     "coordinates": [[round(x, 5), round(y, 5)]
                                                     for x, y in simplify(pts, 0.0002)]},
                        "properties": {"surface": cls, "kind": kind}})
    stats = {"pieces": len(pieces), "edges": len(edges), "dropped_disconnected_pieces": dropped}
    return edges, display, stats


# ------------------------------------------------------------------ places
_TYPE_WORDS = {
    "settlement": ("Населённый пункт", "Елді мекен", "Settlement"),
    "fuel": ("АЗС", "ЖҚС", "Fuel station"),
    "water": ("Источник воды", "Су көзі", "Water point"),
    "sacred": ("Сакральное место", "Киелі орын", "Sacred site"),
    "sight": ("Достопримечательность", "Көрікті жер", "Sight"),
    "overnight": ("Место ночлега", "Түнейтін орын", "Overnight place"),
}
_NOTE = {
    "fuel": ("Наличие топлива не проверено.", "Жанармайдың бар-жоғы тексерілмеген.",
             "Fuel availability is not verified."),
    "water": ("Пригодность воды для питья не проверена.", "Судың ішуге жарамдылығы тексерілмеген.",
              "Whether the water is drinkable is not verified."),
    "sacred": ("Правила посещения в базе отсутствуют - уточните на месте.",
               "Келу ережелері базада жоқ - орнында нақтылаңыз.",
               "Visiting rules are not in the database - ask on site."),
}


def _names(tags: dict, kind: str, osm_id: int) -> dict[str, list[str]]:
    base = tags.get("name") or tags.get("brand")
    ru = tags.get("name:ru") or base
    kk = tags.get("name:kk") or base
    en = tags.get("name:en") or (to_latin(base).title() if base else None)
    out = {}
    for lang, val, word in (("ru", ru, _TYPE_WORDS[kind][0]), ("kk", kk, _TYPE_WORDS[kind][1]),
                            ("en", en, _TYPE_WORDS[kind][2])):
        if val:
            out[lang] = list(dict.fromkeys([val, base] if base and base != val else [val]))
        else:
            out[lang] = [f"{word} #{osm_id}"]
    return out


def build_places(ex: Extract, edges: list[dict], source: str, source_date: str) -> tuple[list[dict], dict]:
    # grid index of graph nodes (main component only)
    cell = 0.05
    grid: dict[tuple[int, int], list[tuple[str, float, float]]] = defaultdict(list)
    seen = set()
    for f in edges:
        p, cs = f["properties"], f["geometry"]["coordinates"]
        for nid, (x, y) in ((p["from"], cs[0]), (p["to"], cs[-1])):
            if nid not in seen:
                seen.add(nid)
                grid[(int(x // cell), int(y // cell))].append((nid, x, y))

    def nearest(x, y, max_km):
        gx, gy = int(x // cell), int(y // cell)
        best = None
        r = max(1, int(math.ceil(max_km / (111.0 * cell))) + 1)
        for i in range(gx - r, gx + r + 1):
            for j in range(gy - r, gy + r + 1):
                for nid, nx, ny in grid.get((i, j), ()):
                    d = haversine_km((x, y), (nx, ny))
                    if d <= max_km and (best is None or d < best[1]):
                        best = (nid, d)
        return best

    places, counts, snapped = [], defaultdict(int), 0
    used_ids = set()
    for poi in ex.pois:
        kind = poi_type(poi.tags)
        if kind is None:
            continue
        pid = f"osm:{poi.kind[0]}{poi.id}"
        if pid in used_ids:
            continue
        used_ids.add(pid)
        words = _TYPE_WORDS[kind]
        detail = ", ".join(f"{k}={v}" for k, v in poi.tags.items()
                           if k in ("place", "amenity", "natural", "man_made", "historic", "tourism", "religion"))
        note = _NOTE.get(kind, ("", "", ""))
        desc = {
            "ru": f"{words[0]} по данным OpenStreetMap ({detail}). {note[0]}".strip(),
            "kk": f"OpenStreetMap деректері бойынша {words[1].lower()} ({detail}). {note[1]}".strip(),
            "en": f"{words[2]} according to OpenStreetMap ({detail}). {note[2]}".strip(),
        }
        rec = {"id": pid, "names": _names(poi.tags, kind, poi.id),
               "coordinates": [round(poi.lon, 6), round(poi.lat, 6)], "type": kind,
               "synthetic": False, "source": source, "source_date": source_date,
               "fields": {"description": desc}}
        for tag, field in (("opening_hours", "hours"), ("phone", "phone"), ("contact:phone", "phone")):
            if poi.tags.get(tag):
                v = poi.tags[tag]
                rec["fields"][field] = {"ru": v, "kk": v, "en": v}
        hit = nearest(poi.lon, poi.lat, SNAP_KM.get(kind, SNAP_DEFAULT_KM))
        if hit:
            rec["node"] = hit[0]
            snapped += 1
        places.append(rec)
        counts[kind] += 1
    places.sort(key=lambda p: (p["type"], p["id"]))
    return places, {"places": dict(counts), "places_on_graph": snapped}


# ------------------------------------------------------------------ main
def import_osm(pbf: str | Path, out_dir: str | Path, bbox=MANGYSTAU_BBOX, *, template_dir: str | Path | None = None,
               progress=None) -> dict:
    pbf, out = Path(pbf), Path(out_dir)
    ex = read_extract(pbf, tuple(bbox), way_filter=is_road, poi_filter=lambda t: poi_type(t) is not None,
                      area_filter=lambda t: area_kind(t) is not None, progress=progress)
    if ex.timestamp:
        date = datetime.fromtimestamp(ex.timestamp, tz=timezone.utc).date().isoformat()
    else:
        date = datetime.fromtimestamp(pbf.stat().st_mtime, tz=timezone.utc).date().isoformat()
    source = f"OpenStreetMap contributors (ODbL 1.0), extract {pbf.name}"
    edges, display, gstats = build_graph(ex)
    places, pstats = build_places(ex, edges, source, date)

    (out / "geo").mkdir(parents=True, exist_ok=True)
    (out / "kb").mkdir(parents=True, exist_ok=True)
    meta = {"synthetic": False, "source": source, "source_date": date, "bbox": list(bbox),
            "license": "ODbL 1.0 - (c) OpenStreetMap contributors - https://www.openstreetmap.org/copyright",
            "heuristics": [
                "surface class inferred from highway/tracktype where OSM has no surface tag (surface_source=inferred)",
                "no_coverage and sor are not in OSM: always false - fill them from coverage/sor data",
                "open_terrain = track or dirt/offroad surface",
                "only the largest connected road network is kept"]}
    (out / "geo" / "roads.geojson").write_text(json.dumps(
        {"type": "FeatureCollection", "name": "safetrip_roads_osm", "metadata": meta, "features": edges},
        ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    areas = build_areas(ex)
    (out / "geo" / "areas.json").write_text(json.dumps(
        {"name": "safetrip_map_areas", "metadata": {"source": source, "source_date": date,
                                                    "license": meta["license"], "bbox": list(bbox),
                                                    "note": "drawing only; sea assembled from coastline"},
         **areas}, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    (out / "geo" / "roads_display.geojson").write_text(json.dumps(
        {"type": "FeatureCollection", "name": "safetrip_roads_display", "metadata": meta, "features": display},
        ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    with open(out / "kb" / "places.jsonl", "w", encoding="utf-8") as fh:
        for p in places:
            fh.write(json.dumps(p, ensure_ascii=False) + "\n")
    syn = out / "kb" / "synonyms.json"
    if not syn.exists():
        syn.write_text('{"_note": "place-name variants for the assistant; fill in by hand"}\n', encoding="utf-8")
    tpl = Path(template_dir) if template_dir else None
    if tpl and (tpl / "mitigations.csv").exists():
        shutil.copyfile(tpl / "mitigations.csv", out / "mitigations.csv")
    (out / "ATTRIBUTION.md").write_text(
        "# Data attribution\n\n"
        f"Road graph and places: (c) OpenStreetMap contributors, ODbL 1.0 "
        f"(https://www.openstreetmap.org/copyright). Source file: {pbf.name}, data date {date}.\n\n"
        "This directory is a derived database; under the ODbL it must be shared under the same licence "
        "if you distribute it.\n\nHeuristics applied (not facts from OSM):\n\n"
        + "".join(f"- {h}\n" for h in meta["heuristics"]), encoding="utf-8")
    astats = {f"areas_{k}": len(v) for k, v in areas.items()}
    return {"out": str(out), "source_date": date, "bbox": list(bbox), **ex.stats, **gstats, **pstats, **astats}
