"""Map-look areas from an OSM extract: sea (assembled from coastline), islands, lakes,
built-up areas, salt flats and green areas. Used only for drawing the app's map; the risk
engine and router never read them.

Sea assembly (OSM convention: along a `natural=coastline` way, land is on the LEFT and water
on the RIGHT):
  1. coastline ways are cut to the bounding box (nodes outside it are not kept) and joined
     end-to-start into chains, by node id;
  2. closed chains: counter-clockwise = island (land inside), clockwise = water;
  3. open chains enter and leave through the box edge. A water polygon is traced clockwise
     (interior on the right): follow a chain to its exit, walk CLOCKWISE along the box edge to
     the next chain entry, follow that chain, ... until back at the first chain.
Only closed ways are used for lakes/towns (multipolygon relations are not read).
"""
from __future__ import annotations

from .geom import ring_area, simplify_ring

COAST = "coast"
TOWN_LANDUSE = {"residential", "commercial", "retail"}
GREEN = {("leisure", "park"), ("landuse", "grass"), ("landuse", "forest"), ("landuse", "meadow"),
         ("natural", "wood"), ("landuse", "orchard"), ("landuse", "cemetery")}


def area_kind(tags: dict) -> str | None:
    if tags.get("natural") == "coastline":
        return COAST
    if tags.get("natural") == "water" or tags.get("landuse") in ("reservoir", "basin") or tags.get("water"):
        return "water"
    if tags.get("natural") in ("salt_pond",) or tags.get("landuse") == "salt_pond" or \
            (tags.get("natural") == "wetland" and tags.get("wetland") in ("saltmarsh", "saltern", None)):
        return "salt"
    if tags.get("landuse") in TOWN_LANDUSE:
        return "town"
    if tags.get("landuse") == "industrial":
        return "industrial"
    if set(tags.items()) & GREEN:
        return "green"
    return None


def _runs(ex, way):
    """Consecutive in-bbox stretches of a way: lists of (node_id, (lon, lat))."""
    runs, run = [], []
    for r in way.refs:
        c = ex.coord(r)
        if c is None:
            if len(run) > 1:
                runs.append(run)
            run = []
        else:
            run.append((r, c))
    if len(run) > 1:
        runs.append(run)
    return runs


def join_chains(runs: list[list]) -> list[list]:
    """Join runs end->start by node id. Returns chains as lists of (id, (lon, lat))."""
    by_start: dict[int, int] = {}
    for i, r in enumerate(runs):
        by_start.setdefault(r[0][0], i)
    used = [False] * len(runs)
    chains = []
    # start from runs whose start is nobody's end (open chain heads) first, then the rest (rings)
    ends = {r[-1][0] for r in runs}
    order = [i for i, r in enumerate(runs) if r[0][0] not in ends] + list(range(len(runs)))
    for i in order:
        if used[i]:
            continue
        used[i] = True
        chain = list(runs[i])
        while True:
            j = by_start.get(chain[-1][0])
            if j is None or used[j]:
                break
            used[j] = True
            chain.extend(runs[j][1:])
            if chain[-1][0] == chain[0][0]:
                break
        chains.append(chain)
    return chains


class _Box:
    def __init__(self, bbox):
        self.w, self.s, self.e, self.n = bbox
        self.W, self.H = self.e - self.w, self.n - self.s
        self.P = 2 * self.W + 2 * self.H
        # clockwise from the top-left corner (north up): top, right, bottom, left
        self.corners = [(0.0, (self.w, self.n)), (self.W, (self.e, self.n)),
                        (self.W + self.H, (self.e, self.s)), (2 * self.W + self.H, (self.w, self.s))]

    def project(self, p):
        """(perimeter parameter, point on the edge) of the box edge nearest to p."""
        x = min(max(p[0], self.w), self.e)
        y = min(max(p[1], self.s), self.n)
        d = [abs(y - self.n), abs(x - self.e), abs(y - self.s), abs(x - self.w)]
        k = d.index(min(d))
        if k == 0:
            return x - self.w, (x, self.n)
        if k == 1:
            return self.W + (self.n - y), (self.e, y)
        if k == 2:
            return self.W + self.H + (self.e - x), (x, self.s)
        return 2 * self.W + self.H + (y - self.s), (self.w, y)

    def corners_between(self, a: float, b: float) -> list:
        """Box corners passed when walking clockwise from parameter a to b."""
        span = (b - a) % self.P
        out = []
        for t, pt in self.corners:
            dt = (t - a) % self.P
            if 0 < dt < span:
                out.append((dt, pt))
        return [pt for _, pt in sorted(out)]


def assemble_sea(chains: list[list], bbox) -> tuple[list, list]:
    """(sea polygons, islands) from coastline chains. Rings are lists of (lon, lat)."""
    box = _Box(bbox)
    sea, islands, open_chains = [], [], []
    for ch in chains:
        pts = [c for _, c in ch]
        if ch[0][0] == ch[-1][0] and len(pts) >= 4:
            (islands if ring_area(pts) > 0 else sea).append(pts)
        else:
            t_in, p_in = box.project(pts[0])
            t_out, p_out = box.project(pts[-1])
            open_chains.append({"pts": [p_in] + pts + [p_out], "t_in": t_in, "t_out": t_out})
    unused = set(range(len(open_chains)))
    while unused:
        first = min(unused)
        unused.discard(first)
        ring = list(open_chains[first]["pts"])
        cur = first
        for _ in range(len(open_chains) + 1):
            t_out = open_chains[cur]["t_out"]
            cands = list(unused) + [first]
            nxt = min(cands, key=lambda j: ((open_chains[j]["t_in"] - t_out) % box.P, j != first))
            ring += box.corners_between(t_out, open_chains[nxt]["t_in"])
            if nxt == first:
                break
            ring += open_chains[nxt]["pts"]
            unused.discard(nxt)
            cur = nxt
        if len(ring) >= 4:
            sea.append(ring)
    return sea, islands


def build_areas(ex, *, tol_deg: float = 0.0003, min_area_deg2: float = 2e-6) -> dict:
    """{'sea', 'islands', 'water', 'town', 'industrial', 'salt', 'green'}: lists of rings."""
    coast_runs = []
    out: dict[str, list] = {k: [] for k in ("sea", "islands", "water", "town", "industrial", "salt", "green")}
    for w in ex.areas:
        kind = area_kind(w.tags)
        if kind == COAST:
            coast_runs += _runs(ex, w)
            continue
        if kind is None or len(w.refs) < 4 or w.refs[0] != w.refs[-1]:
            continue
        pts = [ex.coord(r) for r in w.refs]
        if any(p is None for p in pts):
            continue  # partly outside the box: skip rather than draw a wrong shape
        if abs(ring_area(pts)) >= min_area_deg2:
            out[kind].append(pts)
    if coast_runs:
        sea, islands = assemble_sea(join_chains(coast_runs), ex.bbox)
        out["sea"], out["islands"] = sea, [i for i in islands if abs(ring_area(i)) >= min_area_deg2]
    for k, rings in out.items():
        simple = []
        for r in rings:
            s = simplify_ring(r, tol_deg)
            if len(s) >= 4:
                simple.append([[round(x, 5), round(y, 5)] for x, y in s])
        out[k] = simple
    return out
