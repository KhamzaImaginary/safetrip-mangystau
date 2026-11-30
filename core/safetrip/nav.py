"""Offline routing and turn-by-turn instructions for navigation (runs inside the app's engine).

Free/open approach: our own A* search over the OpenStreetMap road graph imported by
`safetrip import-osm` (data ODbL, (c) OpenStreetMap contributors). No server, no network.

* The RISK ENGINE keeps the brief's rule (shortest path by length, lexicographic tie-break).
* NAVIGATION uses the FASTEST path by the brief's surface speeds (asphalt 60, grader 40,
  dirt 30, offroad 15 km/h); 4WD-only edges are avoided for 2WD vehicles when possible
  (heavy penalty, not forbidden, so a route is still found) and restricted edges likewise.

plan_route(ds, points) -> {distance_km, drive_min, coords, steps, legs, snapped}
Each step: type (depart|turn|continue|surface|arrive), modifier, location [lon, lat],
distance_km (length of the stretch that follows), road, surface, instruction {ru, kk, en}.
"""
from __future__ import annotations

import heapq
import math

from .osm.importer import haversine_km

MAX_SPEED_KMH = 60.0
PENALTY = 10.0          # cost multiplier for 4WD-only edges (2WD vehicle) and restricted edges
SNAP_MAX_KM = 25.0      # farther than this from any road: refuse instead of inventing a route


class NavError(ValueError):
    pass


# ------------------------------------------------------------------ snapping
def _grid(graph):
    g = getattr(graph, "_nav_grid", None)
    if g is None:
        g = {}
        for n, (x, y) in graph.node_coords.items():
            g.setdefault((int(x // 0.05), int(y // 0.05)), []).append((n, x, y))
        graph._nav_grid = g
    return g


def snap(ds, lat: float, lon: float) -> tuple[str, float]:
    """Nearest graph node to a position: (node id, distance km)."""
    g = _grid(ds.graph)
    gx, gy = int(lon // 0.05), int(lat // 0.05)
    best = None
    for r in range(0, 12):
        for i in range(gx - r, gx + r + 1):
            for j in range(gy - r, gy + r + 1):
                if max(abs(i - gx), abs(j - gy)) != r:
                    continue
                for n, x, y in g.get((i, j), ()):
                    d = haversine_km((lon, lat), (x, y))
                    if best is None or d < best[1]:
                        best = (n, d)
        if best and best[1] < r * 0.05 * 80:   # ring radius safely beyond the best hit
            break
    if best is None or best[1] > SNAP_MAX_KM:
        raise NavError(f"no road within {SNAP_MAX_KM:.0f} km of {lat:.5f}, {lon:.5f}")
    return best


def resolve_point(ds, p: dict) -> tuple[str, float]:
    if p.get("node"):
        if p["node"] not in ds.graph.nodes:
            raise NavError(f"unknown node {p['node']}")
        return p["node"], 0.0
    if p.get("place"):
        rec = ds.places.get(p["place"])
        if not rec:
            raise NavError(f"unknown place {p['place']}")
        if rec.get("node") and rec["node"] in ds.graph.nodes:
            return rec["node"], 0.0
        c = rec.get("coordinates")
        if not c:
            raise NavError(f"place {p['place']} has no position")
        return snap(ds, c[1], c[0])
    if p.get("lat") is not None and p.get("lon") is not None:
        return snap(ds, float(p["lat"]), float(p["lon"]))
    raise NavError("a point needs node, place, or lat+lon")


# ------------------------------------------------------------------ search
def fastest_path(ds, src: str, dst: str, drive: str = "4WD"):
    """A* on drive minutes; heuristic = straight-line distance at the top speed."""
    if src == dst:
        return []
    coords = ds.graph.node_coords
    goal = coords.get(dst)

    def h(n):
        c = coords.get(n)
        return 60.0 * haversine_km(c, goal) / MAX_SPEED_KMH if (c and goal) else 0.0

    best = {src: 0.0}
    prev = {}
    heap = [(h(src), 0.0, src)]
    while heap:
        _, g, u = heapq.heappop(heap)
        if u == dst:
            break
        if g > best.get(u, math.inf) + 1e-9:
            continue
        for e in ds.graph.out.get(u, ()):
            cost = e.drive_min
            if (e.requires_4wd and drive.upper() != "4WD") or e.restricted:
                cost *= PENALTY
            ng = g + cost
            if ng < best.get(e.dst, math.inf) - 1e-9:
                best[e.dst] = ng
                prev[e.dst] = e
                heapq.heappush(heap, (ng + h(e.dst), ng, e.dst))
    if dst not in prev:
        return None
    path, n = [], dst
    while n != src:
        e = prev[n]
        path.append(e)
        n = e.src
    return path[::-1]


# ------------------------------------------------------------------ instructions
def _pts(ds, e):
    if len(e.coords) >= 2:
        return list(e.coords)
    return [c for c in (ds.node_coords(e.src), ds.node_coords(e.dst)) if c]


def _bearing(a, b) -> float:
    dx = (b[0] - a[0]) * math.cos(math.radians((a[1] + b[1]) / 2))
    dy = b[1] - a[1]
    return math.degrees(math.atan2(dx, dy)) % 360


def turn_modifier(angle: float) -> str | None:
    """Signed turn angle (right positive) -> modifier, None when (nearly) straight."""
    a = abs(angle)
    if a < 25:
        return None
    side = "right" if angle > 0 else "left"
    if a < 50:
        return f"slight {side}"
    if a < 135:
        return side
    if a < 170:
        return f"sharp {side}"
    return "uturn"


_DIR = {
    "left": ("налево", "солға", "left"), "right": ("направо", "оңға", "right"),
    "slight left": ("плавно налево", "сәл солға", "slight left"),
    "slight right": ("плавно направо", "сәл оңға", "slight right"),
    "sharp left": ("резко налево", "күрт солға", "sharp left"),
    "sharp right": ("резко направо", "күрт оңға", "sharp right"),
    "uturn": ("развернитесь", "кері бұрылыңыз", "make a U-turn"),
}
_SURF = {"asphalt": ("асфальт", "асфальт", "asphalt"), "grader": ("грейдер", "грейдер", "gravel road"),
         "dirt": ("грунтовку", "топырақ жол", "dirt road"), "offroad": ("бездорожье", "жолсыз жер", "off-road track")}


def _road(name: str, lang: int) -> str:
    if name:
        return f"«{name}»" if lang < 2 else name
    return ("дороге", "жолмен", "the road")[lang]


def instruction(kind: str, modifier: str | None, road: str, surface: str) -> dict:
    out = {}
    for i, lang in enumerate(("ru", "kk", "en")):
        r = _road(road, i)
        if kind == "depart":
            t = (f"Начните движение по {r}", f"{r} бойынша жолға шығыңыз", f"Head off on {r}")[i]
        elif kind == "arrive":
            t = ("Вы прибыли", "Сіз келдіңіз", "You have arrived")[i]
        elif kind == "surface":
            s = _SURF.get(surface, _SURF["dirt"])[i]
            t = (f"Дорога переходит в {s}", f"Жол {s} болып ауысады", f"The road turns into {s}")[i]
        elif kind == "continue":
            t = (f"Продолжайте по {r}", f"{r} бойынша жалғастырыңыз", f"Continue on {r}")[i]
        elif modifier == "uturn":
            t = _DIR["uturn"][i].capitalize() if i < 2 else "Make a U-turn"
        else:
            d = _DIR[modifier][i]
            t = (f"Поверните {d}" + (f" на {r}" if road else ""),
                 f"{d.capitalize()} бұрылыңыз" + (f", {r}" if road else ""),
                 f"Turn {d}" + (f" onto {r}" if road else ""))[i]
        out[lang] = t
    return out


def build_steps(ds, path) -> list[dict]:
    if not path:
        return []
    steps = []

    def new_step(kind, modifier, e, at):
        steps.append({"type": kind, "modifier": modifier, "location": [round(at[0], 6), round(at[1], 6)],
                      "distance_km": 0.0, "road": e.name, "surface": e.surface,
                      "instruction": instruction(kind, modifier, e.name, e.surface)})

    first = _pts(ds, path[0])
    new_step("depart", None, path[0], first[0])
    for prev_e, e in zip([None] + path[:-1], path):
        if prev_e is not None:
            a, b = _pts(ds, prev_e), _pts(ds, e)
            angle = (_bearing(b[0], b[1]) - _bearing(a[-2], a[-1]) + 540) % 360 - 180 if len(a) > 1 and len(b) > 1 else 0
            mod = turn_modifier(angle)
            junction = len(ds.graph.out.get(e.src, ())) > 2   # a real choice of roads here
            if mod and (junction or abs(angle) >= 50):
                new_step("turn", mod, e, b[0])
            elif e.name and e.name.casefold() != prev_e.name.casefold() and steps[-1]["road"].casefold() != e.name.casefold():
                new_step("continue", None, e, b[0])
            elif prev_e.surface == "asphalt" and e.surface in ("dirt", "offroad") and steps[-1]["surface"] == "asphalt":
                new_step("surface", None, e, b[0])
        steps[-1]["distance_km"] += e.length_km
    last = _pts(ds, path[-1])[-1]
    steps.append({"type": "arrive", "modifier": None, "location": [round(last[0], 6), round(last[1], 6)],
                  "distance_km": 0.0, "road": path[-1].name, "surface": path[-1].surface,
                  "instruction": instruction("arrive", None, "", "")})
    for s in steps:
        s["distance_km"] = round(s["distance_km"], 3)
    return steps


# ------------------------------------------------------------------ public
def plan_route(ds, points: list[dict], drive: str = "4WD") -> dict:
    if len(points) < 2:
        raise NavError("need at least two points")
    nodes, snapped = [], []
    for p in points:
        n, d = resolve_point(ds, p)
        nodes.append(n)
        snapped.append({"node": n, "distance_km": round(d, 3)})
    path, legs = [], []
    for a, b in zip(nodes, nodes[1:]):
        part = fastest_path(ds, a, b, drive)
        if part is None:
            raise NavError(f"no road connection between {a} and {b}")
        legs.append({"from": a, "to": b, "distance_km": round(sum(e.length_km for e in part), 3),
                     "drive_min": round(sum(e.drive_min for e in part), 1)})
        path += part
    coords: list[list[float]] = []
    for e in path:
        pts = _pts(ds, e)
        coords += [[round(x, 6), round(y, 6)] for x, y in (pts[1:] if coords else pts)]
    return {"ok": True, "distance_km": round(sum(e.length_km for e in path), 3),
            "drive_min": round(sum(e.drive_min for e in path), 1),
            "coords": coords, "steps": build_steps(ds, path), "legs": legs, "snapped": snapped,
            "edges": [e.id for e in path],
            "surfaces_km": {s: round(sum(e.length_km for e in path if e.surface == s), 3)
                            for s in sorted({e.surface for e in path})},
            "attribution": "Route: SafeTrip offline router; map data (c) OpenStreetMap contributors, ODbL"}
