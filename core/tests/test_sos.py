import json
from datetime import timedelta

import pytest
from conftest import REPO

from safetrip.fmt import parse_dt
from safetrip.sos import SOS_MAX_CHARS, SosWatchdog, compose, to_latin

CASES = json.loads((REPO / "schemas" / "fixtures" / "sos_cases.json").read_text(encoding="utf-8"))["cases"]


@pytest.mark.parametrize("case", CASES)
def test_shared_fixture_cases(case):
    assert compose(**case["input"]) == case["expected"]


def test_always_short_latin_ascii():
    r = compose(lon=51.0, lat=43.0, approx=False, people=12, vehicles=3, drive="4WD", water_left_l=100,
                description="Ұзақ сипаттама " * 40, return_by="2026-11-28T18:00:00+05:00", trip_id="T-001")
    assert r["status"] == "prepared" and len(r["text"]) <= SOS_MAX_CHARS and r["text"].isascii()


def test_asks_for_coordinates():
    r = compose(lon=None, lat=None, approx=True, people=2, vehicles=1, drive="4WD", water_left_l=5,
                description="stuck")
    assert r["status"] == "needs_input" and r["missing"] == ["coordinates"]


def test_transliteration_kk_ru():
    assert to_latin("Қазақ жолы, Ащы") == "qazaq zholy, ashchy"


NOW = parse_dt("2026-11-28T10:00:00+05:00")
RET = "2026-11-28T18:00:00+05:00"


def test_dead_mans_switch_fires_after_control_time():
    w = SosWatchdog()
    w.arm(RET, NOW, "T-001")
    assert not w.tick(parse_dt(RET))                    # exactly at control time: not yet
    assert w.tick(parse_dt(RET) + timedelta(minutes=1), "SOS ...")
    assert w.s.state == "prepared" and w.s.reason == "control_time_passed"
    w.mark_sent(parse_dt(RET) + timedelta(hours=1))
    assert w.s.state == "sent"


def test_back_online_or_check_in_disarms():
    w = SosWatchdog()
    w.arm(RET, NOW)
    w.report_online(NOW + timedelta(hours=2))
    assert w.s.state == "cancelled" and w.s.reason == "back_online"
    w = SosWatchdog()
    w.arm(RET, NOW)
    w.check_in(NOW + timedelta(hours=1))
    assert w.s.reason == "checked_in"


def test_online_after_alarm_does_not_silently_cancel():
    w = SosWatchdog()
    w.arm(RET, NOW)
    w.tick(parse_dt(RET) + timedelta(minutes=5))
    w.report_online(parse_dt(RET) + timedelta(minutes=10))
    assert w.s.state == "prepared"                       # the user must confirm or cancel


def test_invalid_transitions():
    w = SosWatchdog()
    with pytest.raises(ValueError):
        w.mark_sent(NOW)
    with pytest.raises(ValueError):
        w.arm("2026-11-28T09:00:00+05:00", NOW)          # control time in the past
