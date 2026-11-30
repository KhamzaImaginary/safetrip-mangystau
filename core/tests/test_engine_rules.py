"""Rule-by-rule engine tests beyond Appendix A."""
from conftest import edge, keyset, make_ds, t001_graph, trip

from safetrip.engine import assess
from safetrip.graph import Graph


def test_t002_same_sor_two_days_counts_only_wet_day():
    # Brief 4.7 example: S has 0 mm on day 1 and 6 mm on day 2 -> only (T-002, sor_wet, S, 2).
    ds = make_ds([edge("S", "A", "B", 30, "dirt", sor=True)])
    t = trip(("A", "B"), trip_id="T-002", full=500)
    t["days"] = [
        {"day": 1, "nodes": ["A", "B"], "start_at": "2026-11-28T09:00:00+05:00",
         "weather": {"temp_c": 15, "gust_m_s": 3, "rain_72h_mm": 0}},
        {"day": 2, "nodes": ["A", "B"], "start_at": "2026-11-29T09:00:00+05:00",
         "weather": {"temp_c": 15, "gust_m_s": 3, "rain_72h_mm": 6}},
    ]
    r, _ = assess(t, ds)
    assert keyset(r) == {("sor_wet", "S", 2)}


def test_segment_weather_overrides_day_weather():
    ds = make_ds([edge("S", "A", "B", 30, "dirt", sor=True)])
    t = trip(("A", "B"), weather={"temp_c": 15, "gust_m_s": 3, "rain_72h_mm": 0})
    t["days"][0]["segment_weather"] = {"S": {"rain_72h_mm": 7}}
    r, _ = assess(t, ds)
    assert keyset(r) == {("sor_wet", "S", 1)}


def test_lexicographic_tie_break_on_edge_ids():
    g = Graph([edge("b1", "A", "X", 10), edge("b2", "X", "B", 10),
               edge("a9", "A", "Y", 10), edge("a1", "Y", "B", 10)])
    assert [e.id for e in g.shortest_path("A", "B")] == ["a9", "a1"]
    # string order, not numeric: "e10" < "e2"
    g2 = Graph([edge("e2", "A", "B", 5), edge("e10", "A", "B", 5)])
    assert [e.id for e in g2.shortest_path("A", "B")] == ["e10"]


def test_shorter_path_beats_lexicographic_order():
    g = Graph([edge("a", "A", "X", 10), edge("b", "X", "B", 10), edge("z", "A", "B", 15)])
    assert [e.id for e in g.shortest_path("A", "B")] == ["z"]


def test_directed_edges_only():
    g = Graph([edge("AB", "A", "B", 10)])
    assert g.shortest_path("B", "A") is None


def test_missing_value_gives_insufficient_data_not_green(t001):
    del t001["vehicle"]["fuel_fraction"]
    r, _ = assess(t001, make_ds(t001_graph()))
    assert r["risk"] == "insufficient_data"
    assert "vehicle.fuel_fraction" in r["missing"]
    assert "vehicle.fuel_fraction" in r["summary_en"]


def test_unknown_node_and_no_route_are_named():
    r, _ = assess(trip(("A", "Z")), make_ds(t001_graph()))
    assert r["risk"] == "insufficient_data" and "node Z (not in graph)" in r["missing"]
    r, _ = assess(trip(("C", "A")), make_ds(t001_graph()))
    assert "route C->A (no path in graph)" in r["missing"]


def test_refuel_at_available_station_splits_interval():
    ds = make_ds([edge("AB", "A", "B", 150), edge("BC", "B", "C", 150)])
    r, _ = assess(trip(("A", "C"), full=200, frac=1.0, fuel_available=["B"]), ds)
    assert r["factors"] == []
    r, _ = assess(trip(("A", "C"), full=200, frac=1.0), ds)        # no station: 300 km on 200 km tank
    assert keyset(r) == {("fuel_gap", "A-C", 1)}
    assert r["mitigations"] == [{"code": "carry_extra_fuel", "param": "140"}]


def test_no_coverage_run_sums_adjacent_edges():
    ds = make_ds([edge("e1", "A", "B", 60, no_coverage=True), edge("e2", "B", "C", 50, no_coverage=True)])
    r, _ = assess(trip(("A", "C"), full=500), ds)
    assert keyset(r) == {("no_coverage_long", "A-C", 1)}
    assert r["factors"][0]["evidence"] == {"distance_km": 110, "drive_min": 110}
    assert r["risk"] == "yellow"                       # two vehicles not needed: road is not off-road


def test_no_coverage_exactly_100km_and_time_rule():
    ds = make_ds([edge("e1", "A", "B", 100, no_coverage=True)])
    assert assess(trip(("A", "B"), full=500), ds)[0]["factors"] == []
    ds = make_ds([edge("e1", "A", "B", 31, "offroad", no_coverage=True)])     # 124 min > 120
    assert ("no_coverage_long", "A-B", 1) in keyset(assess(trip(("A", "B"), vehicles=2, full=500), ds)[0])


def test_long_drive_threshold():
    ds = make_ds([edge("e", "A", "B", 480)])
    assert assess(trip(("A", "B"), full=1000), ds)[0]["factors"] == []
    ds = make_ds([edge("e", "A", "B", 481)])
    r, _ = assess(trip(("A", "B"), full=1000), ds)
    assert keyset(r) == {("long_drive", "day", 1)}


def test_heat_water():
    ds = make_ds(t001_graph())
    hot = {"temp_c": 39, "gust_m_s": 3, "rain_72h_mm": 0}
    r, _ = assess(trip(water=9, weather=hot), ds)       # 9 L / 2 people / 1 day = 4.5 < 5
    assert keyset(r) == {("heat_water", "A-C", 1)}
    assert r["mitigations"] == [{"code": "carry_water", "param": "1"}]
    assert assess(trip(water=10, weather=hot), ds)[0]["factors"] == []          # exactly 5 L
    assert assess(trip(water=9, weather={**hot, "temp_c": 38}), ds)[0]["factors"] == []


def test_wind_dust_and_vehicle_mismatch_and_permit():
    ds = make_ds([edge("o", "A", "B", 30, open_terrain=True), edge("r", "B", "C", 20, requires_4wd=True),
                  edge("z", "C", "D", 10, restricted=True, zone="Z1")])
    r, _ = assess(trip(("A", "D"), weather={"temp_c": 18, "gust_m_s": 15, "rain_72h_mm": 0}), ds)
    assert keyset(r) == {("permit_required", "Z1", 1)} and r["risk"] == "yellow"
    r, _ = assess(trip(("A", "D"), drive="2WD", weather={"temp_c": 18, "gust_m_s": 16, "rain_72h_mm": 0}), ds)
    assert keyset(r) == {("wind_dust", "o", 1), ("vehicle_mismatch", "r", 1), ("permit_required", "Z1", 1)}
    assert r["risk"] == "red"


def test_astronomical_sunset_fallback_for_settlement():
    aktau = [edge("AB", "A", "B", 60, coords=((51.17, 43.65), (51.9, 43.6)))]
    ds = make_ds(aktau)
    late = trip(("A", "B"), start="2026-11-28T18:30:00+05:00", point_types={"B": "settlement"})
    r, calc = assess(late, ds)                       # arrival 19:30, sunset ~18:00
    assert keyset(r) == {("after_sunset", "B", 1)}
    sun = next(c for c in calc if c["ref"].endswith("#sun"))
    assert sun["checks"][0]["method"] == "astronomical"
    early = trip(("A", "B"), start="2026-11-28T12:00:00+05:00", point_types={"B": "settlement"})
    assert assess(early, ds)[0]["factors"] == []


def test_settlement_without_window_or_coordinates_is_insufficient():
    r, _ = assess(trip(point_types={"C": "settlement"}), make_ds(t001_graph()))
    assert r["risk"] == "insufficient_data"
    assert any("night_windows for C" in m for m in r["missing"])


def test_stops_delay_arrival_but_not_drive_time():
    t = trip(("A", "C"), start="2026-11-28T15:00:00+05:00")
    t["days"][0]["stops"] = [{"node": "B", "duration_min": 30}]
    t["days"][0]["night_windows"] = [{"node": "C", "sunset_at": "2026-11-28T17:00:00+05:00",
                                      "next_sunrise_at": "2026-11-29T08:00:00+05:00"}]
    r, calc = assess(t, make_ds(t001_graph()))
    assert keyset(r) == {("after_sunset", "C", 1)}                     # 15:00 + 120 + 30 = 17:30
    route = next(c for c in calc if c["ref"].endswith("#route"))
    assert route["days"][0]["drive_min"] == 120


def test_same_factor_same_place_same_day_counted_once():
    ds = make_ds([edge("x1", "A", "B", 10, "offroad", offroad=True, no_coverage=True),
                  edge("x2", "B", "A", 10, "offroad", offroad=True, no_coverage=True)])
    r, _ = assess(trip(("A", "B", "A", "B"), full=500), ds)
    codes = [(f["code"], f["segment"]) for f in r["factors"]]
    assert codes.count(("single_vehicle_offroad", "x1")) == 1
