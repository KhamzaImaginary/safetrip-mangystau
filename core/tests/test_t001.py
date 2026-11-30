"""The brief's control example T-001 (section 5.1) must be reproduced exactly."""
from safetrip.assistant import Assistant
from safetrip.engine import assess

EXPECTED_ASSESS = {
    "trip_id": "T-001", "risk": "red",
    "segments": [{"id": "A-C", "distance_km": 90, "drive_min": 120}],
    "factors": [{"code": "fuel_gap", "segment": "A-C", "day": 1,
                 "evidence": {"distance_km": 90, "available_range_km": 100}}],
    "mitigations": [{"code": "fuel_at_start"}],
    "summary_ru": "На старте доступно 100 км хода. До конца маршрута 90 км без заправки. "
                  "Пополните запас топлива до выезда.",
    "summary_kk": "Жолға шыққанда 100 км жүріс қоры бар. Маршрут соңына дейін жанармай құйылмайтын 90 км. "
                  "Жолға шығар алдында жанармай қорын толықтырыңыз.",
    "summary_en": "The 90 km route exceeds 80% of the available 100 km range. Refuel before departure.",
}

EXPECTED_ANSWER = {"qid": "Q-001", "answer": "Да. Расчётное прибытие в 16:00, закат в 17:00. Запас времени — один час.",
                   "citations": ["calc:T-001#route"], "abstained": False}


def test_assess_t001_exact(repo_ds, t001):
    result, calc = assess(t001, repo_ds)
    assert result == EXPECTED_ASSESS


def test_assess_t001_arrival_is_16_00(repo_ds, t001):
    _, calc = assess(t001, repo_ds)
    route = next(c for c in calc if c["ref"] == "calc:T-001#route")
    seg = route["days"][0]["segments"][0]
    assert seg["arrive_at"] == "2026-11-28T16:00:00+05:00"
    assert seg["edges"] == ["AB", "BC"]


def test_ask_q001_exact(repo_ds):
    q = {"qid": "Q-001", "lang": "ru", "question": "Успею ли до заката?",
         "context": {"trip_id": "T-001", "node": "A", "target": "C", "now": "2026-11-28T14:00:00+05:00"}}
    out, calc = Assistant(repo_ds).ask(q)
    assert {k: out[k] for k in EXPECTED_ANSWER} == EXPECTED_ANSWER
    assert calc[0]["ref"] == "calc:T-001#route" and calc[0]["margin_min"] == 60
