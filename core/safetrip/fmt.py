"""Time zone, rounding and number/time formatting helpers.

All times in SafeTrip are UTC+5 (Aktau). Thresholds are always compared on raw
floats; the helpers here are only for display/output (brief section 4.4).
"""
from __future__ import annotations

import math
from datetime import datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal

TZ = timezone(timedelta(hours=5))


def parse_dt(value: str) -> datetime:
    """Parse ISO 8601; naive values are taken as UTC+5."""
    if value.endswith("Z"):
        value = value[:-1] + "+00:00"
    dt = datetime.fromisoformat(value)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=TZ)
    return dt.astimezone(TZ)


def iso(dt: datetime) -> str:
    return dt.astimezone(TZ).isoformat(timespec="seconds")


def hhmm(dt: datetime) -> str:
    return dt.astimezone(TZ).strftime("%H:%M")


def _half_up(x: float, places: int) -> Decimal:
    q = Decimal(1).scaleb(-places)
    return Decimal(repr(x)).quantize(q, rounding=ROUND_HALF_UP)


def km(x: float) -> int | float:
    """Distance for output: 0.1 km, integers printed without '.0'."""
    d = _half_up(x, 1)
    return int(d) if d == d.to_integral_value() else float(d)


def minutes(x: float) -> int:
    """Time for output: nearest minute."""
    return int(_half_up(x, 0))


def num(x: float, places: int = 1) -> int | float:
    d = _half_up(x, places)
    return int(d) if d == d.to_integral_value() else float(d)


def num_text(x: float, lang: str, places: int = 1) -> str:
    """Number as text; ru/kk use a decimal comma."""
    v = num(x, places)
    s = str(v)
    return s.replace(".", ",") if lang in ("ru", "kk") else s


def ceil_int(x: float) -> int:
    return int(math.ceil(x - 1e-9))
