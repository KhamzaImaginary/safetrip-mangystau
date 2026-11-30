"""Map areas: sea assembled from coastline, islands, closed-way areas, ring simplification."""
from safetrip.osm.areas import area_kind, assemble_sea, build_areas, join_chains
from safetrip.osm.geom import ring_area, simplify_ring
from safetrip.osm.pbf import OsmWay


class FakeExtract:
    def __init__(self, coords, areas, bbox=(0, 0, 10, 10)):
        self._c, self.areas, self.bbox = coords, areas, bbox

    def coord(self, nid):
        return self._c.get(nid)


def test_open_coastline_closes_clockwise_along_the_box():
    # enters on the left edge, leaves on the bottom: water (right-hand side) is the bottom-left square
    chain = [(1, (0, 5)), (2, (5, 5)), (3, (5, 0))]
    sea, islands = assemble_sea([chain], (0, 0, 10, 10))
    assert islands == [] and len(sea) == 1
    assert ring_area(sea[0]) == -25.0 and (0, 0) in sea[0] and (10, 10) not in sea[0]


def test_two_chains_and_an_island():
    # water on the right of each: a sea band across the middle (y 3..6), entering/leaving both sides
    a = [(1, (0, 6)), (2, (10, 6))]          # eastward along y=6: water south of it
    b = [(3, (10, 3)), (4, (0, 3))]          # westward along y=3: water north of it
    island = [(5, (4, 4)), (6, (6, 4)), (7, (6, 5)), (8, (4, 5)), (5, (4, 4))]   # counter-clockwise
    sea, islands = assemble_sea([a, b, island], (0, 0, 10, 10))
    assert len(sea) == 1 and abs(ring_area(sea[0])) == 30.0 and ring_area(sea[0]) < 0
    assert len(islands) == 1 and ring_area(islands[0]) > 0


def test_join_chains_by_node_id():
    runs = [[(2, (1, 0)), (3, (2, 0))], [(1, (0, 0)), (2, (1, 0))]]
    chains = join_chains(runs)
    assert [[i for i, _ in c] for c in chains] == [[1, 2, 3]]


def test_build_areas_kinds_and_ring_simplification():
    sq = {1: (1, 1), 2: (3, 1), 3: (3, 3), 4: (1, 3)}
    coast = {10: (0, 8), 11: (10, 8)}
    ex = FakeExtract({**sq, **coast}, [
        OsmWay(1, {"landuse": "residential"}, [1, 2, 3, 4, 1]),
        OsmWay(2, {"natural": "water"}, [1, 2, 3, 4, 1]),
        OsmWay(3, {"natural": "coastline"}, [10, 11]),
        OsmWay(4, {"highway": "track"}, [1, 2]),
    ])
    out = build_areas(ex, min_area_deg2=0.1)
    assert len(out["town"]) == 1 and len(out["water"]) == 1 and len(out["sea"]) == 1
    assert len(out["town"][0]) >= 4                      # a closed ring survives simplification
    assert ring_area([tuple(p) for p in out["sea"][0]]) == -80.0   # eastward coast: water south (y 0..8)


def test_kinds():
    assert area_kind({"natural": "coastline"}) == "coast"
    assert area_kind({"landuse": "industrial"}) == "industrial"
    assert area_kind({"natural": "wetland", "wetland": "saltmarsh"}) == "salt"
    assert area_kind({"leisure": "park"}) == "green" and area_kind({"building": "yes"}) is None
    ring = [(0, 0), (1, 0), (1, 1), (0, 1), (0, 0)]
    assert len(simplify_ring(ring, 0.01)) == 5
