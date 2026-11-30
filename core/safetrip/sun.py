"""Astronomical sunset/sunrise, used only when a trip does not supply
sunset_at / next_sunrise_at for a point (brief 4.2).

Method: NOAA solar-position equations (after Meeus, "Astronomical Algorithms"),
evaluated at local noon, apparent sunrise/sunset at zenith 90.833 deg
(refraction + solar disc). Accuracy is about +/- 1-2 minutes at Mangystau
latitudes, which is far inside the brief's tolerance. No elevation correction.
"""
from __future__ import annotations

import math
from datetime import date, datetime, timedelta

from .fmt import TZ

TZ_HOURS = 5.0


def _sun_minutes(d: date, lat: float, lon: float) -> tuple[float, float] | None:
    jd = d.toordinal() + 1721424.5 + (12.0 - TZ_HOURS) / 24.0  # Julian day at local noon
    t = (jd - 2451545.0) / 36525.0
    l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)) % 360.0
    m = 357.52911 + t * (35999.05029 - 0.0001537 * t)
    e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
    mr = math.radians(m)
    c = (math.sin(mr) * (1.914602 - t * (0.004817 + 0.000014 * t))
         + math.sin(2 * mr) * (0.019993 - 0.000101 * t)
         + math.sin(3 * mr) * 0.000289)
    omega = math.radians(125.04 - 1934.136 * t)
    app_long = math.radians(l0 + c - 0.00569 - 0.00478 * math.sin(omega))
    eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
    eps = math.radians(eps0 + 0.00256 * math.cos(omega))
    decl = math.asin(math.sin(eps) * math.sin(app_long))
    y = math.tan(eps / 2) ** 2
    l0r = math.radians(l0)
    eqtime = 4 * math.degrees(
        y * math.sin(2 * l0r) - 2 * e * math.sin(mr) + 4 * e * y * math.sin(mr) * math.cos(2 * l0r)
        - 0.5 * y * y * math.sin(4 * l0r) - 1.25 * e * e * math.sin(2 * mr))
    latr = math.radians(lat)
    cos_ha = (math.cos(math.radians(90.833)) / (math.cos(latr) * math.cos(decl))
              - math.tan(latr) * math.tan(decl))
    if not -1.0 <= cos_ha <= 1.0:
        return None  # polar day/night: not relevant for Mangystau
    ha = math.degrees(math.acos(cos_ha))
    noon = 720.0 - 4.0 * lon - eqtime + TZ_HOURS * 60.0
    return noon - 4.0 * ha, noon + 4.0 * ha


def sunrise_sunset(d: date, lon: float, lat: float) -> tuple[datetime, datetime] | None:
    r = _sun_minutes(d, lat, lon)
    if r is None:
        return None
    base = datetime(d.year, d.month, d.day, tzinfo=TZ)
    return (base + timedelta(minutes=r[0]), base + timedelta(minutes=r[1]))


def night_windows_around(moment: datetime, lon: float, lat: float) -> list[tuple[datetime, datetime]]:
    """The two (sunset, next sunrise) windows that can contain `moment`."""
    d = moment.astimezone(TZ).date()
    out = []
    for day0 in (d - timedelta(days=1), d):
        a = sunrise_sunset(day0, lon, lat)
        b = sunrise_sunset(day0 + timedelta(days=1), lon, lat)
        if a and b:
            out.append((a[1], b[0]))
    return out


METHOD = "NOAA solar position (Meeus), zenith 90.833 deg, UTC+5, evaluated at local noon"
