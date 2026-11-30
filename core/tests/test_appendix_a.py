"""Brief Appendix A control cases, including every exact-threshold boundary."""
from conftest import edge, keyset, make_ds, t001_graph, trip

from safetrip.assistant import Assistant
from safetrip.engine import assess


def test_fuel_exactly_80_percent_is_not_a_gap(t001):
    t001["vehicle"]["fuel_fraction"] = 0.5625          # 200 * 0.5625 = 112.5 km; 90 km = exactly 80 %
    r, _ = assess(t001, make_ds(t001_graph()))
    assert r["factors"] == [] and r["risk"] == "green"


def _sor_ds():
    return make_ds([edge("S", "A", "B", 30, "dirt", sor=True)])


def test_sor_5mm_no_factor_6mm_red():
    r5, _ = assess(trip(("A", "B"), weather={"temp_c": 18, "gust_m_s": 3, "rain_72h_mm": 5}), _sor_ds())
    r6, _ = assess(trip(("A", "B"), weather={"temp_c": 18, "gust_m_s": 3, "rain_72h_mm": 6}), _sor_ds())
    assert r5["risk"] == "green" and r5["factors"] == []
    assert keyset(r6) == {("sor_wet", "S", 1)} and r6["risk"] == "red"
    assert r6["mitigations"] == [{"code": "avoid_wet_sor"}]


def _night_trip(start):
    t = trip(("A", "C"), start=start)
    t["days"][0]["night_windows"] = [{"node": "C", "sunset_at": "2026-11-28T17:00:00+05:00",
                                      "next_sunrise_at": "2026-11-29T08:00:00+05:00"}]
    return t


def test_arrival_0030_after_sunset_yellow():
    r, _ = assess(_night_trip("2026-11-28T22:30:00+05:00"), make_ds(t001_graph()))   # +120 min -> 00:30
    assert keyset(r) == {("after_sunset", "C", 1)} and r["risk"] == "yellow"
    assert r["factors"][0]["evidence"]["arrival_at"] == "2026-11-29T00:30:00+05:00"
    assert r["mitigations"] == [{"code": "depart_earlier", "param": "450"}]


def test_arrival_exactly_at_sunset_no_factor():
    r, _ = assess(_night_trip("2026-11-28T15:00:00+05:00"), make_ds(t001_graph()))   # arrival 17:00
    assert r["factors"] == [] and r["risk"] == "green"


def test_arrival_exactly_at_sunrise_no_factor():
    r, _ = assess(_night_trip("2026-11-29T06:00:00+05:00"), make_ds(t001_graph()))   # arrival 08:00
    assert r["factors"] == []


def test_single_vehicle_offroad_without_coverage_120km_red():
    ds = make_ds([edge("X", "A", "B", 120, "offroad", offroad=True, no_coverage=True)])
    r, _ = assess(trip(("A", "B"), full=500), ds)
    assert keyset(r) == {("no_coverage_long", "A-B", 1), ("single_vehicle_offroad", "X", 1)}
    assert r["risk"] == "red"
    assert r["segments"][0]["drive_min"] == 480          # exactly 480 -> no long_drive


def test_camp_30m_no_factor_29m_yellow():
    for dist, expect in ((30, set()), (29, {("cliff_camp", "K1", 1)})):
        r, _ = assess(trip(camps=[{"id": "K1", "day": 1, "node": "C", "cliff_distance_m": dist}]),
                      make_ds(t001_graph()))
        assert keyset(r) == expect
        assert r["risk"] == ("green" if not expect else "yellow")


def test_sacred_site_only_is_green_with_rules_from_record():
    # Synthetic sacred place: the skeleton must not invent rules for real sites.
    sacred = {"id": "S1", "names": {"ru": ["Святыня S1"], "kk": ["S1 киелі орны"], "en": ["Sacred site S1"]},
              "node": "C", "coordinates": [52.28, 43.56], "type": "sacred", "synthetic": True,
              "source": "test", "source_date": "2026-11-28",
              "fields": {"rules": {"ru": "Тестовое правило: соблюдайте тишину.", "kk": "Сынақ ережесі: тыныштық сақтаңыз.",
                                   "en": "Test rule: keep quiet."}}}
    r, _ = assess(trip(), make_ds(t001_graph(), places=[sacred]))
    assert keyset(r) == {("sacred_site_rules", "S1", 1)} and r["risk"] == "green"
    assert "Test rule: keep quiet." in r["summary_en"]
    assert r["factors"][0]["evidence"]["rules_ref"] == "kb:place:S1#rules"
    assert r["mitigations"] == [{"code": "follow_site_rules", "param": "S1"}]


def test_missing_fact_abstains_in_each_language(repo_ds):
    a = Assistant(repo_ds)
    for q, lang in (("Какие правила посещения Бекет-Ата?", "ru"), ("Бекет атаға бару ережелері қандай?", "kk"),
                    ("What are the visiting rules at Beket-Ata?", "en")):
        out, _ = a.ask({"qid": "x", "question": q})
        assert out["abstained"] is True and out["citations"] == []
        assert out["lang"] == lang
        assert out["missing"] and out["missing"][0].startswith("kb_record:")
