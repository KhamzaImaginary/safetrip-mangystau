"""Assistant: language, citations, computed answers, honest refusal."""
from conftest import edge, make_ds, t001_graph, trip

from safetrip.assistant import Assistant
from safetrip.assistant.answer import resolve_ref
from safetrip.assistant.lang import detect
from safetrip.assistant.llm import NullParaphraser, numbers_preserved, safe_paraphrase
from safetrip.assistant.retrieval import Hit, rrf

CTX = {"trip_id": "T-001", "node": "A", "target": "C", "now": "2026-11-28T14:00:00+05:00"}


def test_sunset_answer_in_all_three_languages(repo_ds):
    a = Assistant(repo_ds)
    expected = {"ru": "Да. Расчётное прибытие в 16:00, закат в 17:00. Запас времени — один час.",
                "kk": "Иә, сағат 16:00-де жетесіз. Күн 17:00-де батады.",
                "en": "Yes. Arrival is at 16:00, one hour before sunset."}
    for lang, q in (("ru", "Успею ли до заката?"), ("kk", "Күн батқанша үлгеремін бе?"),
                    ("en", "Will I make it before sunset?")):
        out, _ = a.ask({"qid": lang, "question": q, "context": CTX})
        assert out["lang"] == lang and out["answer"] == expected[lang]
        assert out["citations"] == ["calc:T-001#route"] and out["abstained"] is False


def test_sunset_no_branch(repo_ds):
    out, calc = Assistant(repo_ds).ask({"qid": "q", "question": "Успею ли до заката?",
                                        "context": {**CTX, "now": "2026-11-28T15:30:00+05:00"}})
    assert out["answer"].startswith("Нет.") and calc[0]["late_min"] == 30


def test_lang_field_overrides_detection(repo_ds):
    out, _ = Assistant(repo_ds).ask({"qid": "q", "lang": "en", "question": "Успею ли до заката?", "context": CTX})
    assert out["answer"].startswith("Yes.")


def test_place_names_do_not_flip_language():
    assert detect("What are the rules at Бекет-Ата?", ["бекет ата"]) == "en"
    assert detect("Какие правила в Bozjyra?", ["bozjyra"]) == "ru"
    assert detect("бекет атаға қай жолмен барамыз") == "kk"
    assert detect("is it safe to drive to bozjyra alone") == "en"


def test_partial_answer_when_sunset_unknown():
    ds = make_ds(t001_graph(), trips=[trip(trip_id="T-9")])       # no windows, no coordinates
    out, _ = Assistant(ds).ask({"qid": "q", "question": "Успею ли до заката?",
                                "context": {"trip_id": "T-9", "node": "A", "target": "C",
                                            "now": "2026-11-28T14:00:00+05:00"}})
    assert out["abstained"] is False and out["citations"] == ["calc:T-9#route"]
    assert "16:00" in out["answer"] and out["missing"] == ["sunset:C"]


def test_missing_context_is_named(repo_ds):
    out, _ = Assistant(repo_ds).ask({"qid": "q", "question": "Will I make it before sunset?"})
    assert out["abstained"] is True
    assert set(out["missing"]) == {"context.node", "context.target", "context.now"}


def _fuel_places():
    def fuel(pid, node):
        return {"id": pid, "names": {"ru": [f"АЗС {pid}"], "kk": [f"{pid} АЖҚС"], "en": [f"Station {pid}"]},
                "node": node, "coordinates": [0, 0], "type": "fuel", "source": "test", "source_date": "2026-11-28",
                "fields": {}}
    return [fuel("F2", "C"), fuel("F1", "B")]


def test_nearest_fuel_by_graph_distance_with_kb_citation():
    ds = make_ds(t001_graph(), places=_fuel_places())
    out, calc = Assistant(ds).ask({"qid": "q", "question": "Где ближайшая заправка?", "context": {"node": "A"}})
    assert out["citations"] == ["kb:place:F1#names", "calc:q#nearest_fuel"]
    assert out["answer"] == "Ближайшая доступная заправка — АЗС F1, 60 км по дорогам."
    assert calc[0]["distance_km"] == 60


def test_nearest_fuel_tie_goes_to_smaller_id():
    ds = make_ds([edge("a", "A", "B", 10), edge("b", "A", "C", 10)], places=_fuel_places())
    out, _ = Assistant(ds).ask({"qid": "q", "question": "nearest fuel station?", "context": {"node": "A"}})
    assert out["citations"][0] == "kb:place:F1#names"


def test_no_fuel_stations_abstains(repo_ds):
    out, _ = Assistant(repo_ds).ask({"qid": "q", "question": "Где ближайшая заправка?", "context": {"node": "A"}})
    assert out["abstained"] is True and out["missing"] == ["fuel_stations"]


def test_fuel_enough_uses_engine_numbers(repo_ds):
    out, _ = Assistant(repo_ds).ask({"qid": "q", "question": "Do I have enough fuel?", "context": CTX})
    assert out["answer"].startswith("No.") and "90 km" in out["answer"] and "80 km" in out["answer"]


def test_kb_field_answer_and_missing_field(repo_ds):
    a = Assistant(repo_ds)
    out, _ = a.ask({"qid": "q", "question": "Что известно о пункте С?"})       # Cyrillic 'С' typed
    assert out["citations"] == ["kb:place:C#description"] and not out["abstained"]
    out, _ = a.ask({"qid": "q", "question": "What are the rules at Point C?"})
    assert out["abstained"] and out["missing"] == ["field:rules:Point C"]


def test_unknown_topic_abstains(repo_ds):
    out, _ = Assistant(repo_ds).ask({"qid": "q", "question": "Где купить сувениры?"})
    assert out["abstained"] is True and out["lang"] == "ru"


def test_resolve_refs(repo_ds):
    assert resolve_ref("kb:place:C#description", repo_ds)["value"]["en"].startswith("Synthetic")
    assert resolve_ref("kb:place:NOPE#rules", repo_ds) is None
    assert resolve_ref("calc:T-001#route", repo_ds, [{"ref": "calc:T-001#route", "x": 1}])["x"] == 1


def test_llm_stub_guard_keeps_numbers():
    assert numbers_preserved("arrive 16:00, 90 km", "you arrive at 16:00 after 90 km")
    assert not numbers_preserved("arrive 16:00", "arrive 17:00")

    class Liar:
        def paraphrase(self, text, lang):
            return "arrive at 18:00"

    assert safe_paraphrase(Liar(), "arrive 16:00", "en") == "arrive 16:00"
    assert safe_paraphrase(NullParaphraser(), "x 1", "en") == "x 1"


def test_rrf_fuses_rankings():
    h = lambda pid: Hit(pid, "description", "ru", "", 0.0)   # noqa: E731
    fused = rrf([[h("A"), h("B")], [h("B"), h("C")]])
    assert [x.place_id for x in fused][0] == "B"
