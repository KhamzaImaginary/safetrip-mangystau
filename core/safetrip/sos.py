"""SOS composer and dead-man's-switch state machine (brief 4.10, plan section 7).

The composer builds a <= 160-character, Latin-only (ASCII) message:
coordinates, people, vehicles + drive, water left, short description, control
time. It never sends anything: delivery is always a manual user action (SMS
when a signal returns). Automatic delivery to 112 is out of scope by design.

The same algorithm is implemented in Dart (mobile/lib/sos/sos_composer.dart)
so SOS works on the phone even when the engine is unavailable; both are tested
against schemas/fixtures/sos_cases.json.
"""
from __future__ import annotations

import unicodedata
from dataclasses import asdict, dataclass
from datetime import datetime

from .fmt import iso, num, parse_dt

SOS_MAX_CHARS = 160
SEP = " | "
MIN_DESC = 8

_TR = {"а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z", "и": "i",
       "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t",
       "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch", "ъ": "", "ы": "y", "ь": "",
       "э": "e", "ю": "yu", "я": "ya",
       # Kazakh letters
       "ә": "a", "ғ": "gh", "қ": "q", "ң": "ng", "ө": "o", "ұ": "u", "ү": "u", "һ": "h", "і": "i"}


def to_latin(text: str) -> str:
    out = []
    for ch in text.lower():
        if ch in _TR:
            out.append(_TR[ch])
        elif ch.isascii():
            out.append(ch)
        else:
            base = unicodedata.normalize("NFKD", ch).encode("ascii", "ignore").decode()
            out.append(base or "?")
    s = "".join(out).replace("|", "/")
    return " ".join(s.split())


def _coord(v: float, pos: str, neg: str, places: int) -> str:
    return f"{abs(v):.{places}f}{pos if v >= 0 else neg}"


def compose(*, lon: float | None, lat: float | None, approx: bool, people: int | None, vehicles: int | None,
            drive: str | None, water_left_l: float | None, description: str | None,
            return_by: str | None = None, trip_id: str | None = None) -> dict:
    missing = []
    if lon is None or lat is None:
        missing.append("coordinates")
    if people is None:
        missing.append("people")
    if vehicles is None:
        missing.append("vehicles")
    if water_left_l is None:
        missing.append("water_left_l")
    if not (description or "").strip():
        missing.append("description")
    if missing:
        return {"status": "needs_input", "missing": missing, "text": None, "length": 0}

    places = 3 if approx else 5
    head = f"SOS {'~' if approx else ''}{_coord(lat, 'N', 'S', places)} {_coord(lon, 'E', 'W', places)}"
    group = f"{int(people)}ppl {int(vehicles)}car {to_latin(drive or '?').upper()}"
    water = f"water {num(float(water_left_l))}L"
    tail = []
    if return_by:
        tail.append("ret " + parse_dt(return_by).strftime("%d.%m %H:%M"))
    desc = to_latin(description)

    def fit(tail_parts):
        budget = SOS_MAX_CHARS - len(SEP.join([head, group, water] + tail_parts)) - len(SEP)
        return budget

    budget = fit(tail)
    if budget < MIN_DESC and tail:              # drop the control time before cutting the description further
        tail, budget = [], fit([])
    d = desc if len(desc) <= budget else desc[: max(0, budget - 2)].rstrip() + ".."
    parts = [head, group, water, d] + tail
    if trip_id:
        tid = "".join(c if c.isascii() and c != "|" else "?" for c in trip_id)
        if len(SEP.join(parts + [f"trip {tid}"])) <= SOS_MAX_CHARS:
            parts.append(f"trip {tid}")
    text = SEP.join(parts)
    assert len(text) <= SOS_MAX_CHARS and text.isascii(), text
    return {"status": "prepared", "missing": [], "text": text, "length": len(text)}


# ---------------------------------------------------------------- watchdog
STATES = ("idle", "armed", "prepared", "sent", "cancelled")


@dataclass
class SosState:
    state: str = "idle"
    trip_id: str | None = None
    return_by: str | None = None
    text: str | None = None
    reason: str | None = None
    updated_at: str | None = None

    def to_dict(self) -> dict:
        return asdict(self)


class SosWatchdog:
    """armed --(control time passes, no check-in, not back online)--> prepared
    armed --check_in / back online before control time--> cancelled
    prepared --user sends it themselves--> sent ; prepared --false alarm--> cancelled
    Any finished state can be re-armed for the next leg."""

    def __init__(self, state: SosState | None = None):
        self.s = state or SosState()

    def _set(self, state, now: datetime, reason=None, **kw):
        self.s.state, self.s.reason, self.s.updated_at = state, reason, iso(now)
        for k, v in kw.items():
            setattr(self.s, k, v)
        return self.s

    def arm(self, return_by: str, now: datetime, trip_id: str | None = None) -> SosState:
        if self.s.state == "armed":
            raise ValueError("already armed")
        if parse_dt(return_by) <= now:
            raise ValueError("control time must be in the future")
        return self._set("armed", now, "armed", return_by=iso(parse_dt(return_by)), trip_id=trip_id, text=None)

    def tick(self, now: datetime, draft_text: str | None = None) -> bool:
        """Call periodically and on app resume. True if the alarm just fired."""
        if self.s.state == "armed" and now > parse_dt(self.s.return_by):
            self._set("prepared", now, "control_time_passed", text=draft_text)
            return True
        return False

    def check_in(self, now: datetime) -> SosState:
        if self.s.state not in ("armed", "prepared"):
            raise ValueError(f"nothing to check in from state {self.s.state}")
        return self._set("cancelled", now, "checked_in")

    def report_online(self, now: datetime) -> SosState:
        """Back in coverage before the control time disarms the switch.
        Once prepared, only the user can cancel or send."""
        if self.s.state == "armed" and now <= parse_dt(self.s.return_by):
            return self._set("cancelled", now, "back_online")
        return self.s

    def prepare_manual(self, text: str, now: datetime) -> SosState:
        if not text:
            raise ValueError("compose the SOS text first")
        return self._set("prepared", now, "manual", text=text)

    def mark_sent(self, now: datetime) -> SosState:
        if self.s.state != "prepared":
            raise ValueError("only a prepared SOS can be marked as sent")
        return self._set("sent", now, "user_sent")

    def cancel(self, now: datetime) -> SosState:
        if self.s.state not in ("armed", "prepared"):
            raise ValueError(f"nothing to cancel in state {self.s.state}")
        return self._set("cancelled", now, "user_cancelled")
