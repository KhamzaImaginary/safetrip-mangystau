"""Directed road graph and route calculation (brief 4.1, plan section 5.1).

Shortest path by length on directed edges; among equal-length paths the
lexicographically first sequence of edge IDs wins. Implemented exactly (not by
heap ordering): Dijkstra from the source and to the target, then a greedy walk
that always takes the smallest edge ID that stays on a shortest path.
"""
from __future__ import annotations

import heapq
import json
import math
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

SPEED_KMH = {"asphalt": 60.0, "grader": 40.0, "dirt": 30.0, "offroad": 15.0}
_EPS = 1e-9


def _close(a: float, b: float) -> bool:
    return math.isclose(a, b, rel_tol=1e-12, abs_tol=_EPS)


@dataclass(frozen=True)
class Edge:
    id: str
    src: str
    dst: str
    length_km: float
    surface: str
    offroad: bool = False
    requires_4wd: bool = False
    no_coverage: bool = False
    sor: bool = False
    open_terrain: bool = False
    restricted: bool = False
    zone: str | None = None
    coords: tuple = field(default=(), compare=False, repr=False)
    name: str = field(default="", compare=False, repr=False)      # display only (navigation)
    highway: str = field(default="", compare=False, repr=False)   # display only (navigation)

    @property
    def speed_kmh(self) -> float:
        return SPEED_KMH[self.surface]

    @property
    def drive_min(self) -> float:
        return 60.0 * self.length_km / self.speed_kmh

    @property
    def is_offroad(self) -> bool:
        return self.offroad or self.surface == "offroad"


class GraphError(ValueError):
    pass


class Graph:
    def __init__(self, edges: list[Edge]):
        self.edges: dict[str, Edge] = {}
        self.out: dict[str, list[Edge]] = defaultdict(list)
        self.inc: dict[str, list[Edge]] = defaultdict(list)
        self.node_coords: dict[str, tuple[float, float]] = {}
        for e in edges:
            if e.id in self.edges:
                raise GraphError(f"duplicate edge id {e.id!r}")
            if e.surface not in SPEED_KMH:
                raise GraphError(f"edge {e.id}: unknown surface {e.surface!r}")
            if not e.length_km > 0:
                raise GraphError(f"edge {e.id}: length_km must be > 0")
            self.edges[e.id] = e
            self.out[e.src].append(e)
            self.inc[e.dst].append(e)
            if e.coords:
                self.node_coords.setdefault(e.src, tuple(e.coords[0]))
                self.node_coords.setdefault(e.dst, tuple(e.coords[-1]))
        for lst in self.out.values():
            lst.sort(key=lambda e: e.id)

    @property
    def nodes(self) -> set[str]:
        return set(self.out) | set(self.inc)

    # --- loading -----------------------------------------------------------
    @classmethod
    def from_geojson(cls, path: str | Path) -> "Graph":
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        edges = []
        for f in data.get("features", []):
            p = f.get("properties") or {}
            geom = f.get("geometry") or {}
            coords = tuple(tuple(c[:2]) for c in geom.get("coordinates", [])) if geom.get("type") == "LineString" else ()
            try:
                edges.append(Edge(
                    id=str(p["id"]), src=str(p["from"]), dst=str(p["to"]),
                    length_km=float(p["length_km"]), surface=str(p["surface"]),
                    offroad=bool(p.get("offroad", False)), requires_4wd=bool(p.get("requires_4wd", False)),
                    no_coverage=bool(p.get("no_coverage", False)), sor=bool(p.get("sor", False)),
                    open_terrain=bool(p.get("open_terrain", False)), restricted=bool(p.get("restricted", False)),
                    zone=p.get("zone"), coords=coords,
                    name=str(p.get("name") or ""), highway=str(p.get("highway") or "")))
            except KeyError as exc:
                raise GraphError(f"edge feature missing property {exc}") from None
        return cls(edges)

    # --- shortest paths ----------------------------------------------------
    def _dijkstra(self, start: str, reverse: bool = False) -> dict[str, float]:
        adj = self.inc if reverse else self.out
        dist = {start: 0.0}
        heap = [(0.0, start)]
        while heap:
            d, u = heapq.heappop(heap)
            if d > dist.get(u, math.inf) + _EPS:
                continue
            for e in adj.get(u, ()):
                v = e.src if reverse else e.dst
                nd = d + e.length_km
                if nd < dist.get(v, math.inf) - _EPS:
                    dist[v] = nd
                    heapq.heappush(heap, (nd, v))
        return dist

    def distances_from(self, src: str) -> dict[str, float]:
        return self._dijkstra(src)

    def shortest_path(self, src: str, dst: str) -> list[Edge] | None:
        """Edges of the shortest path src->dst; [] if src == dst; None if unreachable."""
        if src == dst:
            return []
        dist_from = self._dijkstra(src)
        if dst not in dist_from:
            return None
        dist_to = self._dijkstra(dst, reverse=True)
        total = dist_from[dst]
        path: list[Edge] = []
        u, done = src, 0.0
        for _ in range(len(self.edges) + 1):
            if u == dst:
                return path
            step = None
            for e in self.out.get(u, ()):  # sorted by id -> first match is lexicographically smallest
                rest = dist_to.get(e.dst)
                if rest is not None and _close(done + e.length_km + rest, total):
                    step = e
                    break
            if step is None:  # numerical safety net; should not happen
                return None
            path.append(step)
            done += step.length_km
            u = step.dst
        return None
